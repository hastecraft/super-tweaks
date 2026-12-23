-- Group Finder: a window of its own in place of the game's Looking For Group window, with three tabs. Find lists the
-- groups and players looking for a group with filters, sorting and every member's class, level and role; My Listing
-- lists you in one click; Who finds players with quick filters and sortable columns.
-- The game's window opens as before (its key, the eye button, /who), and this one takes its place: the game's window is
-- hidden the moment it shows. Nothing is built until it first opens. While it's closed this tweak costs three rare
-- events (an addon loading, your listing changing, the activities you can use changing). Other files in this folder hang
-- their parts off this module: G.Window, G.Find, G.Listing and G.Who.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret

local G = HST:NewFeature("GroupFinder", {
    name = "Group Finder", category = "pvp", order = 0, command = "lfg", enabledByDefault = false,
    summary = "A Looking For Group window that sorts and filters groups.",
    examples = { "searchOnOpen", "groupWhisper", "sendWhispers" },
    description = "Opens its own window in place of the Looking For Group window, with each group's members, classes "
        .. "and roles, and filters by role, class and level. Double-click a player to invite them, or a group to "
        .. "whisper its leader.",
})
ns.GroupFinder = G

-- The game's Looking For Group window: without it (a client with no C_LFGList) there's nothing to replace.
if not (C_LFGList and C_FriendList and C_FriendList.SendWho) then
    G.info.unavailable = "This client has no Looking For Group window."
end

local GAME_ADDON = "Blizzard_GroupFinder_VanillaStyle"

local defaults = {
    -- Window
    -- scaleKnown: see ns.OwnWindowScale; a default so a shared profile string carries it.
    scale = 1, scaleOverride = false, scaleKnown = false, width = 880, height = 580, locked = false,
    -- Find
    searchOnOpen = true, markNew = true, railCollapsed = {}, sortKey = "best", sortReverse = false,
    -- Who
    whoSort = "level", whoReverse = true,
    -- Whispers
    groupWhisper = "Hi, {level} {class} ({role}) here. Can I join for {activity}?",
    playerWhisper = "Hi, want to join our group for {activity}?",
    sendWhispers = false,
    -- The lists' column widths the player dragged them to, by list (Window.lua List:SavedWidths).
    columns = {},
}

ns.Configure(G, defaults, function(m) return m:BuildOptions() end, "Apply")
-- What you search for and how you list yourself is the character's own, whatever profile it uses.
G.defaults.char = {
    lastTab = "find",
    -- Find
    category = 0, activities = {}, allLevels = false, show = "both", need = {}, plays = {}, classes = {},
    playstyles = {}, hideFull = true, fitsMe = false,
    -- My Listing
    listCategory = 0, listActivities = {}, listPlaystyle = 2, newPlayers = false,
    -- Who
    whoText = "",
}

-- Profiles once held these picks, shared by every character on them. They're dropped, not handed to a character: which
-- one made them isn't known.
local Initialize = G.OnInitialize
function G:OnInitialize()
    Initialize(self)
    for _, saved in pairs(self.db.sv.profiles or {}) do
        for key in pairs(self.defaults.char) do saved[key] = nil end
    end
end

---------------------------------------------------------------------------
-- Helpers the tabs share.
---------------------------------------------------------------------------
-- A value the game may hide: nil when it's secret.
function G.Read(value)
    if IsSecret(value) then return nil end
    return value
end

-- A class's color code and color, by its file name ("WARRIOR").
G.ClassCode, G.ClassColor = ns.ClassCode, ns.ClassColor

-- The game's icons for classes and roles in its group finder.
local classAtlases = {}
function G.ClassAtlas(classFile)
    if IsSecret(classFile) or not classFile then return nil end
    local atlas = classAtlases[classFile]
    if not atlas then
        atlas = "groupfinder-icon-class-" .. classFile:lower()
        classAtlases[classFile] = atlas
    end
    return atlas
end
G.ROLE_ATLAS = { TANK = "groupfinder-icon-role-micro-tank", HEALER = "groupfinder-icon-role-micro-heal",
    DAMAGER = "groupfinder-icon-role-micro-dps" }
G.ROLE_NAMES = { TANK = TANK or "Tank", HEALER = HEALER or "Healer", DAMAGER = DAMAGER or "Damage" }
G.ROLE_ORDER = { "TANK", "HEALER", "DAMAGER" }

-- The classes players can be, in the game's order.
G.CLASSES = { "WARRIOR", "PALADIN", "PRIEST", "SHAMAN", "DRUID", "ROGUE", "MAGE", "WARLOCK", "HUNTER" }
function G.ClassName(classFile)
    return LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[classFile] or classFile
end

-- Playstyles a listing can have, as the game names them, and their icons in the Art folder.
G.PLAYSTYLES = { 1, 2, 3, 4 }
G.PLAYSTYLE_ART = { "Learning", "Relaxed", "Competitive", "Expert" }
local PLAYSTYLE_NAMES = { "Learning", "Relaxed", "Competitive", "Expert" }
local playstyleNames = {}
function G.PlaystyleName(value)
    if not value or value == 0 then return nil end
    local name = playstyleNames[value]
    if name == nil then
        name = PLAYSTYLE_NAMES[value] or false
        if GetGeneralPlaystyleString then
            local ok, text = pcall(GetGeneralPlaystyleString, value)
            if ok and type(text) == "string" and text ~= "" then name = text end
        end
        playstyleNames[value] = name
    end
    return name or nil
end

-- An activity's name, the short one when it has one; and its suggested levels ("50-56").
local activityNames, activityLevels = {}, {}
function G.ActivityName(activityID)
    local name = activityNames[activityID]
    if name == nil then
        local info = C_LFGList.GetActivityInfoTable(activityID)
        name = info and ((info.shortName ~= "" and info.shortName) or info.fullName) or ""
        activityNames[activityID] = name
    end
    return name
end

function G.ActivityLevels(activityID)
    local text = activityLevels[activityID]
    if text == nil then
        local info = C_LFGList.GetActivityInfoTable(activityID)
        local low, high = info and info.minLevelSuggestion or 0, info and info.maxLevelSuggestion or 0
        if low > 0 and high > 0 then
            text = low == high and tostring(low) or (low .. "-" .. high)
        elseif low > 0 then
            text = low .. "+"
        else
            text = ""
        end
        activityLevels[activityID] = text
    end
    return text
end

-- The game's dungeon and raid icons, by the instance's map. Blackrock Spire's upper half shares its map with the
-- lower one.
local INSTANCE_ICONS = {
    [389] = "RagefireChasm", [43] = "WailingCaverns", [36] = "Deadmines", [33] = "ShadowfangKeep",
    [48] = "BlackfathomDeeps", [34] = "StormwindStockades", [90] = "Gnomeregan", [47] = "RazorfenKraul",
    [189] = "ScarletMonastery", [129] = "RazorfenDowns", [70] = "Uldaman", [209] = "ZulFarak", [349] = "Maraudon",
    [109] = "SunkenTemple", [230] = "BlackrockDepths", [229] = "BlackrockSpire", [429] = "DireMaul",
    [329] = "Stratholme", [289] = "Scholomance", [409] = "MoltenCore", [249] = "OnyxiaEncounter",
    [469] = "BlackwingLair", [309] = "ZulGurub", [509] = "AQRuins", [531] = "AQTemple", [533] = "Naxxramas",
    [489] = "WarsongGulch", [529] = "ArathiBasin",
}
local ICON_PATH = "Interface\\LFGFrame\\LFGIcon-"
-- The same icons by their names' letters, longest first ("upperblackrockspire" before "blackrockspire"), for an
-- activity whose map isn't listed or is shared: "Lower Blackrock Spire" holds "blackrockspire".
local iconsByName
local function IconByName(fullName)
    if not iconsByName then
        iconsByName = { "upperblackrockspire" }
        for _, name in pairs(INSTANCE_ICONS) do iconsByName[#iconsByName + 1] = name:lower() end
        table.sort(iconsByName, function(a, b) return #a > #b end)
    end
    local letters = fullName:lower():gsub("[^%a]", "")
    for _, name in ipairs(iconsByName) do
        if letters:find(name, 1, true) then return name end
    end
end
local activityIcons = {}
-- An activity's icon: its dungeon's, raid's or battleground's, else the game's plain one for a dungeon, raid,
-- battleground or quest.
function G.ActivityIcon(activityID)
    local icon = activityIcons[activityID]
    if icon == nil then
        icon = false
        local info = C_LFGList.GetActivityInfoTable(activityID)
        if info then
            local name = IconByName(info.fullName or "") or INSTANCE_ICONS[info.mapID or 0]
            if not name then
                local category = info.categoryID and C_LFGList.GetLfgCategoryInfo(info.categoryID)
                name = (info.isPvpActivity and "Battleground") or ((info.maxNumPlayers or 0) > 5 and "Raid")
                    or (category and category.preferCurrentArea and "Quest") or "Dungeon"
            end
            icon = ICON_PATH .. name
        end
        activityIcons[activityID] = icon
    end
    return icon or nil
end

-- Whether an activity's suggested levels take in yours.
local fits, fitsLevel = {}, nil
function G.ForMyLevel(activityID)
    local level = UnitLevel("player")
    if level ~= fitsLevel then
        wipe(fits)
        fitsLevel = level
    end
    local fit = fits[activityID]
    if fit == nil then
        local info = C_LFGList.GetActivityInfoTable(activityID)
        fit = info and not (info.minLevelSuggestion > 0 and info.minLevelSuggestion > level)
            and not (info.maxLevelSuggestion > 0 and info.maxLevelSuggestion < level) or false
        fits[activityID] = fit
    end
    return fit
end

-- The categories you can search or list in, in the game's order: { { id, name } }.
function G.Categories()
    local list = {}
    local ids = C_LFGList.GetAvailableCategories and C_LFGList.GetAvailableCategories() or {}
    for _, id in ipairs(ids) do
        local info = C_LFGList.GetLfgCategoryInfo(id)
        if info and info.name then list[#list + 1] = { id, info.name } end
    end
    return list
end

-- The activities in a category, the ones for your level only unless all, sorted by suggested level then name. The
-- list is kept until your level or the activities you can use change (G.ForgetActivities): don't change it.
local minLevels, activityLists = {}, {}
local function MinLevel(id)
    local level = minLevels[id]
    if not level then
        local info = C_LFGList.GetActivityInfoTable(id)
        level = info and info.minLevelSuggestion or 0
        minLevels[id] = level
    end
    return level
end
local function ActivityOrder(a, b)
    local la, lb = MinLevel(a), MinLevel(b)
    if la ~= lb then return la < lb end
    return G.ActivityName(a) < G.ActivityName(b)
end
local NONE = {}
function G.Activities(categoryID, all)
    if not categoryID or categoryID == 0 then return NONE end
    local key = categoryID * 2000 + (all and 1000 or UnitLevel("player"))
    local list = activityLists[key]
    if list then return list end
    list = {}
    local ids = C_LFGList.GetAvailableActivities and C_LFGList.GetAvailableActivities(categoryID) or NONE
    for _, id in ipairs(ids) do
        if all or G.ForMyLevel(id) then list[#list + 1] = id end
    end
    table.sort(list, ActivityOrder)
    activityLists[key] = list
    return list
end

function G.ForgetActivities() wipe(activityLists) end

-- The roles you've picked in the game's group finder.
local NO_ROLES = { tank = false, healer = false, dps = true }
function G.MyRoles()
    return C_LFGListRoles.GetRoles() or NO_ROLES
end

-- The roles your class can take.
local TANKS = { WARRIOR = true, PALADIN = true, DRUID = true, SHAMAN = true }
local HEALERS = { PRIEST = true, PALADIN = true, DRUID = true, SHAMAN = true }
local classRoles
function G.ClassRoles()
    if not classRoles then
        local _, classFile = UnitClass("player")
        classRoles = { tank = TANKS[classFile] or false, healer = HEALERS[classFile] or false, dps = true }
    end
    return classRoles
end

-- What a whisper template says, with {level}, {class}, {role}, {activity} and {name} filled in.
function G.FillWhisper(template, activity, name)
    local roles = G.MyRoles()
    local role = roles.tank and G.ROLE_NAMES.TANK or roles.healer and G.ROLE_NAMES.HEALER or G.ROLE_NAMES.DAMAGER
    local className = UnitClass("player")
    local fills = { level = tostring(UnitLevel("player")), class = className or "", role = role:lower(),
        activity = activity or "", name = name or "" }
    return (template:gsub("{(%a+)}", function(key) return fills[key:lower()] end))
end

-- Whispers someone: opens the chat box with the template filled in, or sends it with "Instant Whispers".
function G.Whisper(name, template, activity)
    if IsSecret(name) or not name or name == "" then return end
    local text = template and template ~= "" and G.FillWhisper(template, activity, name) or nil
    if text and G.db.profile.sendWhispers then
        local first = name:match("^(%S+)") or name
        C_ChatInfo.SendChatMessage(text, "WHISPER", nil, name)
        return first
    end
    local util = ChatFrameUtil
    if text and util and util.SendTellWithMessage then
        util.SendTellWithMessage(name, text)
        return
    end
    if util and util.SendTell then
        util.SendTell(name)
    elseif ChatFrame_SendTell then
        ChatFrame_SendTell(name)
    end
    -- The template goes into the chat box the whisper opened.
    if text then
        local box = util and util.GetActiveWindow and util.GetActiveWindow()
            or ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow()
        if box and box.Insert then box:Insert(text) end
    end
end

-- Whether an invite from you would go anywhere: leading (or assisting) a group that still has room, or in none.
-- A full party has to become a raid first, which the game asks you about, so it isn't offered.
function G.CanInvite()
    if not IsInGroup() then return true end
    local lead = UnitIsGroupLeader("player") or UnitIsGroupAssistant("player")
    if IsSecret(lead) or not lead then return false end
    local count = GetNumGroupMembers and GetNumGroupMembers()
    if IsSecret(count) or type(count) ~= "number" then return true end
    return count < (IsInRaid() and 40 or 5)
end

function G.Invite(name)
    if IsSecret(name) or not name or name == "" then return end
    C_PartyInfo.InviteUnit(name)
end

-- The game's own menu for a player (whisper, invite, add friend, ignore and the rest).
function G.PlayerMenu(name)
    if IsSecret(name) or not name or name == "" then return end
    if FriendsFrame_ShowDropdown then FriendsFrame_ShowDropdown(name, 1) end
end

-- How long ago, shortened: "now", "4m", "2h".
function G.Ago(seconds)
    if not seconds or seconds < 60 then return "now" end
    if seconds < 3600 then return math.floor(seconds / 60) .. "m" end
    return math.floor(seconds / 3600) .. "h"
end

---------------------------------------------------------------------------
-- Taking the game's window's place. Its frame comes from a load-on-demand addon, loaded at login. When it shows, this
-- window opens at once (still inside the key press or click that opened it, so the search it starts counts as yours),
-- and the game's is closed a frame later; until then it's invisible. Pressing the key again closes this window, as it
-- would the game's. A tab the game asks for picks that tab here: Who from /who, My Listing from the eye's Edit.
-- The game picks its tab after its window shows, so this window opens on its last tab and changes it a frame later.
---------------------------------------------------------------------------
local GAME_TABS = { [1] = "listing", [2] = "find", [3] = "who" }
local hooked, showingGame, requestedTab, viaShowFrame, toggled, wasOpen, pending, whoNext

-- Shows the game's own window, once, past this one.
function G.ShowGameWindow(tab)
    if not LFGParentFrame then return end
    showingGame = true
    if G.Window.frame then G.Window.frame:Hide() end
    if LFGVanilla_ShowFrame then LFGVanilla_ShowFrame(tab) else ShowUIPanel(LFGParentFrame) end
end

local function Finish()
    pending = false
    local game = LFGParentFrame
    if not game then return end
    -- Shown without LFGVanilla_ShowFrame, the game set its tab first (/who does); through it, only a tab it was given
    -- counts. The key (tab 1, toggled) and the eye's click (no tab) keep this window's tab.
    local tab
    if viaShowFrame then tab = requestedTab else tab = game.selectedTab end
    local wasToggled = toggled
    requestedTab, viaShowFrame, toggled = nil, false, false
    -- In combat the panel manager refuses addon code (an "action blocked" error, and the window stays): the window
    -- itself isn't protected, so it's hidden directly then.
    if game:IsShown() then
        if InCombatLockdown() then game:Hide() else HideUIPanel(game) end
    end
    game:SetAlpha(1)
    local want = GAME_TABS[tab]
    if wasToggled and want == "listing" then want = nil end
    if wasToggled and wasOpen and (not want or want == G.Window.current) then
        wasOpen = false
        G.Window.Close()
        return
    end
    wasOpen = false
    if want then G.Window.Select(want) end
end

local function GameShown(game)
    local who = whoNext
    whoNext = false
    if showingGame or not G:IsEnabled() or G.info.unavailable then return end
    game:SetAlpha(0)
    -- Finish first: it puts the game's window back even if opening this one fails.
    if not pending then
        pending = true
        C_Timer.After(0, Finish)
    end
    wasOpen = G.Window.IsOpen()
    -- A /who result shows the game's window from its event, not a key press or click: open on Who, with no search
    -- (the game blocks one outside a key press or click).
    if not wasOpen then
        if who then G.Window.Open("who") else G.Window.Open(nil, true) end
    end
end

local function HookGame()
    if hooked or not LFGParentFrame then return end
    hooked = true
    LFGParentFrame:HookScript("OnShow", GameShown)
    LFGParentFrame:HookScript("OnHide", function() showingGame = false end)
    -- The game picks Who just before showing its window for a /who result.
    -- This one stays for the session, and every tab in the game's interface goes through it: with the tweak off it
    -- has nothing to remember.
    hooksecurefunc("PanelTemplates_SetTab", function(frame, id)
        if not G:IsEnabled() then return end
        if frame == LFGParentFrame and id == 3 and not frame:IsShown() then whoNext = true end
    end)
    if LFGVanilla_ShowFrame then
        hooksecurefunc("LFGVanilla_ShowFrame", function(tab)
            if pending then requestedTab, viaShowFrame = tab, true end
        end)
    end
    if LFGVanilla_ToggleFrame then
        hooksecurefunc("LFGVanilla_ToggleFrame", function() if pending then toggled = true end end)
    end
end

---------------------------------------------------------------------------
-- Lifecycle.
---------------------------------------------------------------------------
-- When you were listed: set as your listing appears, for "Listed for".
G.listedAt = nil

-- Whether you have a listing (false when the game hides it).
function G.Listed()
    local listed = C_LFGList.HasActiveEntryInfo()
    return not ns.IsSecret(listed) and listed and true or false
end

local function ListingChanged()
    local listed = G.Listed()
    if listed and not G.listedAt then G.listedAt = GetTime() elseif not listed then G.listedAt = nil end
    if G.Window.frame and G.Window.frame:IsShown() then G.Window.ListingChanged() end
end

ns.Listen(G, { "ADDON_LOADED", "LFG_LIST_ACTIVE_ENTRY_UPDATE", "LFG_LIST_AVAILABILITY_UPDATE" }, function(self, event, name)
    if self.info.unavailable then return end
    if event == "ADDON_LOADED" then
        if name == GAME_ADDON then HookGame() end
    elseif event == "LFG_LIST_AVAILABILITY_UPDATE" then
        G.ForgetActivities()
    else
        ListingChanged()
    end
end)

function G:OnListen()
    if self.info.unavailable then return end
    HookGame()
    -- A listing that ended while this was off left its time behind.
    self.listedAt = G.Listed() and (self.listedAt or GetTime()) or nil
end

function G:OnUnlisten()
    if self.Window.frame then self.Window.Close() end
end

function G:Apply()
    if self.Window.frame then self.Window.Apply() end
end

function G:Toggle()
    if self.info.unavailable or not self:IsEnabled() then return end
    if self.Window.IsOpen() then self.Window.Close() else self.Window.Open(nil, true) end
end

function G:ResetPosition()
    local p = self.db.profile
    p.posX, p.posY = nil, nil
    if self.Window.frame then self.Window.Apply() end
end

---------------------------------------------------------------------------
-- Settings.
---------------------------------------------------------------------------
function G:BuildOptions()
    local m = self
    local function apply() m:Apply() end
    local profile, option = ns.OptionsFor(m)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            window = ns.Section("Window", 1, {
                open = { type = "execute", name = "Open Window", order = 1, func = function() m:Toggle() end },
                reset = ns.ResetPositionOption(2, function() m:ResetPosition() end),
                scale = { type = "range", name = "Scale", order = 3, min = 0.6, max = 1.5, step = 0.05,
                    isPercent = true,
                    desc = "Follows the main settings window's scale until you set one here or in the window's title "
                        .. "bar. Click the percentage in that title bar to follow it again.",
                    get = function()
                        return ns.OwnWindowScale(m.db.profile) or ns.Widgets.MainScale()
                    end,
                    set = function(_, v)
                        m.db.profile.scale = v
                        m.db.profile.scaleOverride = true
                        apply()
                    end },
            }),
            find = ns.Section("Find", 2, {
                searchOnOpen = option("toggle", "searchOnOpen", "Search on Open", 1),
                markNew = ns.Option(profile, "toggle", "markNew", "Mark new listings", 2,
                    { desc = "Marks groups and players that weren't there at your last search." }, apply),
            }),
            whispers = ns.Section("Whispers", 3, {
                groupWhisper = option("input", "groupWhisper", "Group Leader Whisper", 1, {
                    width = "full", desc = "{level}, {class}, {role}, {activity} and {name} are filled in. Empty "
                        .. "opens an empty whisper." }),
                playerWhisper = option("input", "playerWhisper", "Player Whisper", 2,
                    { width = "full", desc = "For players looking for a group. The same words in braces are filled in." }),
                sendWhispers = option("toggle", "sendWhispers", "Instant Whispers", 3,
                    { desc = "Whispers are sent right away, without a chat box to change them in first." }),
            }),
        } },
    } }
end

---------------------------------------------------------------------------
-- Settings preview: the Find tab with two groups and a player.
---------------------------------------------------------------------------
function G.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstGroupFinder
    if not v then
        v = W.Panel(frame, 242, 122)
        frame.hstGroupFinder = v
        local x = 8
        for i, name in ipairs({ "Find", "My Listing", "Who" }) do
            local tab = W.Text(v, "GameFontNormalSmall", i == 1 and W.C.accent or W.C.muted)
            tab:SetPoint("TOPLEFT", x, -7)
            tab:SetText(name)
            x = x + tab:GetStringWidth() + 14
        end
        local rows = {
            { "Rax", "SHAMAN", "Sunken Temple", { "WARRIOR", "PRIEST", "SHAMAN" }, "49-52" },
            { "Lirael", "MAGE", "Zul'Farrak", { "DRUID", "MAGE" }, "45-47" },
            { "Argibald", "ROGUE", "Sunken Temple", { "ROGUE" }, "50" },
        }
        for i, row in ipairs(rows) do
            local y = -6 - i * 26
            local name = W.Text(v, "GameFontHighlightSmall")
            name:SetPoint("TOPLEFT", 8, y)
            name:SetText(G.ClassCode(row[2]) .. row[1] .. "|r")
            local activity = W.Text(v, "GameFontDisableSmall")
            activity:SetPoint("TOPLEFT", 8, y - 12)
            activity:SetText(row[3])
            for slot = 1, 5 do
                local icon = v:CreateTexture(nil, "ARTWORK")
                icon:SetSize(13, 13)
                icon:SetPoint("TOPLEFT", 112 + (slot - 1) * 15, y - 4)
                local class = row[4][slot]
                if class then icon:SetAtlas(G.ClassAtlas(class)) else icon:SetColorTexture(1, 1, 1, 0.08) end
            end
            local levels = W.Text(v, "GameFontDisableSmall", nil, "RIGHT")
            levels:SetPoint("TOPRIGHT", v, "TOPRIGHT", -8, y - 4)
            levels:SetText(row[5])
        end
    end
    W.Column(frame, { v })
end
