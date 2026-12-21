-- Auto-Decline: turns down duels, party invites, join requests, guild charters, Battle.net friend requests and shared
-- quests from strangers, all in one tweak. Everyone is turned down unless you choose to let friends, guild members or
-- community members through.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret, ChatLockdown = ns.IsSecret, ns.ChatLockdown

-- Who gets through, kept in the main profile for compatibility with existing profiles and ns.IsTrusted.
HST.defaults.profile = HST.defaults.profile or {}
HST.defaults.profile.trustFriends = false
HST.defaults.profile.trustGuild = false
HST.defaults.profile.trustCommunities = false

-- A realm name as the game writes it in "Name-Realm" (no spaces, dashes or apostrophes), lowercased; nil when blank.
local function Realm(realm)
    if IsSecret(realm) or not realm or realm == "" then return nil end
    return (realm:gsub("[%s%-']", ""):lower())
end
-- Your realm doesn't change during a session, so it's worked out once the game knows it.
local homeRealm
local function HomeRealm()
    if not homeRealm then homeRealm = Realm(ns.RealmName()) end
    return homeRealm
end

-- A character's name and realm. The game leaves the realm off names from your own realm; a name with no realm
-- (and no separate realm given) is on yours. On WoW Forever names are unique across the region and the dash comes
-- before a surname, not a realm: the whole name decides, in any case and with "-" or " " between its parts.
local function Identity(name, realm)
    if ns.RegionalNames() then return ns.NameKey(name), nil end
    local short, own = name:match("^([^%-]+)%-(.+)$")
    if short then return short, Realm(own) end
    return name, Realm(realm) or HomeRealm()
end

-- Same character as the one named short and realm (by Identity) with this GUID, if known: GUIDs when both are known,
-- otherwise the same name on the same realm. Only when a realm can't be worked out at all does the name alone decide.
local function Matches(short, realm, guid, otherName, otherGuid, otherRealm)
    if guid and not IsSecret(otherGuid) and otherGuid then return guid == otherGuid end
    if IsSecret(otherName) or not otherName or otherName == "" then return false end
    local otherShort, other = Identity(otherName, otherRealm)
    if otherShort ~= short then return false end
    return other == nil or realm == nil or other == realm
end

-- Your guildmates, read from the roster once and again only after it changes, so asking about a player is a lookup
-- rather than a walk through the roster (slow for large guilds). By GUID, and by name as Identity gives it: of the
-- members with no GUID (asked with one), and of every member (asked without). A name's value is its realm, true when
-- any realm matches, or a set of realms.
local mateGuids, mateNamesNoGuid, mateNames = {}, {}, {}
local rosterRead, rosterWatch = false, nil
local function AddName(names, short, realm)
    local known = names[short]
    if known == true then return end
    if realm == nil then names[short] = true
    elseif known == nil then names[short] = realm
    elseif type(known) == "string" then
        if known ~= realm then names[short] = { [known] = true, [realm] = true } end
    else known[realm] = true end
end
local function HasName(names, short, realm)
    local known = names[short]
    if known == nil then return false end
    if known == true or realm == nil then return true end
    if type(known) == "string" then return known == realm end
    return known[realm] == true
end
-- Reads the roster when it changed since it was last read. While the game hides any of it, it's read again next time.
local function ReadRoster()
    if rosterRead then return end
    wipe(mateGuids); wipe(mateNamesNoGuid); wipe(mateNames)
    local count, complete = GetNumGuildMembers(), true
    if IsSecret(count) or not count then count, complete = 0, false end
    for i = 1, count do
        local name, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, guid = GetGuildRosterInfo(i)
        local hasGuid = not IsSecret(guid) and guid
        if hasGuid then mateGuids[guid] = true end
        if IsSecret(name) or IsSecret(guid) then complete = false end
        if not IsSecret(name) and name and name ~= "" then
            local short, realm = Identity(name)
            AddName(mateNames, short, realm)
            if not hasGuid then AddName(mateNamesNoGuid, short, realm) end
        end
    end
    if not complete then return end
    rosterRead = true
    -- The next roster change marks it to be read again; nothing listens in between.
    if not rosterWatch then
        rosterWatch = CreateFrame("Frame")
        rosterWatch:SetScript("OnEvent", function(frame) rosterRead = false; frame:UnregisterAllEvents() end)
    end
    rosterWatch:RegisterEvent("GUILD_ROSTER_UPDATE")
    rosterWatch:RegisterEvent("PLAYER_GUILD_UPDATE")
end

-- Community members, cached the same way as the guild roster so stranger checks don't walk every club every time.
local clubGuids, clubNamesNoGuid, clubNames = {}, {}, {}
local clubsRead, clubWatch = false, nil
local CLUB_EVENTS = { "CLUB_MEMBER_ADDED", "CLUB_MEMBER_REMOVED", "CLUB_MEMBER_UPDATED", "CLUB_ADDED", "CLUB_REMOVED",
    "CLUB_STREAMS_LOADED", "CLUB_MEMBERS_UPDATED", "INITIAL_CLUBS_LOADED" }
local function ReadCommunities()
    if clubsRead then return end
    wipe(clubGuids); wipe(clubNamesNoGuid); wipe(clubNames)
    local complete = true
    for _, club in ipairs(C_Club.GetSubscribedClubs() or {}) do
        if not (Enum and Enum.ClubType) or club.clubType == Enum.ClubType.Character then
            -- A club whose members the game hasn't filled in yet reads as empty, and is read again when it tells
            -- us it has them (CLUB_MEMBERS_UPDATED below). Nothing is gained by refusing to remember the read:
            -- a member the game won't name is a stranger either way, and walking every club on every check is
            -- what this is here to stop.
            for _, memberId in ipairs(C_Club.GetClubMembers(club.clubId) or {}) do
                if IsSecret(memberId) then complete = false; break end
                local member = C_Club.GetMemberInfo(club.clubId, memberId)
                if member then
                    local hasGuid = not IsSecret(member.guid) and member.guid
                    if hasGuid then clubGuids[member.guid] = true end
                    if IsSecret(member.name) or IsSecret(member.guid) then complete = false end
                    if not IsSecret(member.name) and member.name and member.name ~= "" then
                        local short, realm = Identity(member.name)
                        AddName(clubNames, short, realm)
                        if not hasGuid then AddName(clubNamesNoGuid, short, realm) end
                    end
                end
            end
        end
    end
    if not complete then return end
    clubsRead = true
    if not clubWatch then
        clubWatch = CreateFrame("Frame")
        clubWatch:SetScript("OnEvent", function(frame) clubsRead = false; frame:UnregisterAllEvents() end)
    end
    for _, event in ipairs(CLUB_EVENTS) do pcall(clubWatch.RegisterEvent, clubWatch, event) end
end

-- True when the player is a character or Battle.net friend, guild member or community member, checking
-- only the groups asked for. With a GUID the game answers for each list itself; the lists are only gone through by
-- name without one (or where the game has no such answer, or hides it).
local function IsIn(name, guid, friends, guild, communities)
    local short, realm = Identity(name)
    if friends and C_FriendList then
        local known = guid and C_FriendList.IsFriend ~= nil
        if known and C_FriendList.IsFriend(guid) then return true end
        for i = 1, known and 0 or C_FriendList.GetNumFriends() or 0 do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info and Matches(short, realm, guid, info.name, info.guid) then return true end
        end
    end
    if friends and C_BattleNet then
        local known = guid and C_BattleNet.GetGameAccountInfoByGUID ~= nil
        if known and C_BattleNet.GetGameAccountInfoByGUID(guid) then return true end
        if not known and BNGetNumFriends and C_BattleNet.GetFriendNumGameAccounts and C_BattleNet.GetFriendGameAccountInfo then
            for i = 1, BNGetNumFriends() or 0 do
                for j = 1, C_BattleNet.GetFriendNumGameAccounts(i) or 0 do
                    local account = C_BattleNet.GetFriendGameAccountInfo(i, j)
                    if account and account.clientProgram == "WoW"
                        and Matches(short, realm, guid, account.characterName, account.playerGuid, account.realmName) then return true end
                end
            end
        end
    end
    if guild and IsInGuild() then
        local member = guid and IsGuildMember and IsGuildMember(guid)
        if not IsSecret(member) and member then return true end
        -- The roster is only asked when the game can't answer by GUID.
        if not (guid and IsGuildMember ~= nil and not IsSecret(member)) then
            ReadRoster()
            if guid and mateGuids[guid] then return true end
            if HasName(guid and mateNamesNoGuid or mateNames, short, realm) then return true end
        end
    end
    -- Community members can't be read while chat is locked down (in some instances): the game hides them from addons
    -- then, and asking about a hidden member is an error.
    if communities and not ChatLockdown() then
        ReadCommunities()
        if guid and clubGuids[guid] then return true end
        if HasName(guid and clubNamesNoGuid or clubNames, short, realm) then return true end
    end
    return false
end

-- A name to print: "someone" when there's none, or when the game hides it from addons (it can't be put in a message).
local function Who(name)
    if IsSecret(name) or not name or name == "" then return "someone" end
    return name
end

-- Whether a player is in any of the chosen groups; for modules with their own choices, such as summons.
function ns.IsFrom(name, guid, friends, guild, communities)
    if IsSecret(name) or not name or name == "" then return false end
    if IsSecret(guid) then guid = nil end
    return IsIn(name, guid, friends, guild, communities)
end

-- Whether the Auto-Decline modules let a player through, per the shared Let Through settings.
function ns.IsTrusted(name, guid)
    local profile = HST.db.profile
    return ns.IsFrom(name, guid, profile.trustFriends, profile.trustGuild, profile.trustCommunities)
end

---------------------------------------------------------------------------
-- Auto-Decline
---------------------------------------------------------------------------
local D = HST:NewFeature("AutoDecline", {
    name = "Auto-Decline", category = "social", order = 5, enabledByDefault = false, command = "decline",
    summary = "Turns down duels, invites, charters, friend requests and shared quests.",
    examples = { "duels", "partyInvites", "charters", "sharedQuests", { "trustFriends", "Let friends through" } },
    description = "Turns down duels, party invites, group join requests, guild charters, Battle.net friend requests "
        .. "and shared quests from strangers. You can let friends, guildmates or community members through.",
    pagePreview = false,
})
ns.AutoDecline = D

-- Settings preview: a duel popup with Decline pressed for you, and the chat line you see instead.
function D.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstDeclined
    if not v then
        v = {}
        frame.hstDeclined = v
        v.popup = W.Popup(frame, { icon = "Interface\\Icons\\Ability_DualWield",
            text = "Gankalot has challenged you to a duel.", buttons = { "Accept", "Decline" }, pick = 2 })
        v.line = W.ChatLine(frame, "Declined a duel from Gankalot.")
        W.Column(frame, { v.popup, 10, v.line })
    end
    local decline = v.popup.buttons[2]
    W.Loop(frame, 4.5, function(t)
        local pressed = t >= 1.1
        if pressed ~= v.pressed then
            v.pressed = pressed
            decline:SetLit(pressed)
            v.popup.mark:SetShown(pressed)
        end
        v.popup:SetAlpha(W.Window(t, 0.1, 1.9, 0.3))
        v.line:SetAlpha(W.Window(t, 1.7, 4.3, 0.3))
    end, 1.4)
end

ns.Configure(D, {
    duels = false, partyInvites = false, joinRequests = false, charters = false, friendRequests = false,
    sharedQuests = false,
}, function(m)
    local function apply() m:Apply() end
    local _, option = ns.OptionsFor(m, apply)
    local _, trustOption = ns.OptionsFor(HST)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            decline = ns.Section("Auto-Decline", 1, {
                duels = option("toggle", "duels", "Duels", 1,
                    { desc = "Turns down duel requests, including duels to the death on Hardcore realms." }),
                partyInvites = option("toggle", "partyInvites", "Party Invites", 2,
                    { desc = "Turns down group invites from strangers." }),
                joinRequests = option("toggle", "joinRequests", "Join Requests", 3,
                    { desc = "Turns down requests to join your group and suggestions to invite someone." }),
                charters = option("toggle", "charters", "Guild Charters", 4,
                    { desc = "Turns down requests to sign guild charters." }),
                friendRequests = option("toggle", "friendRequests", "BNet Friend Requests", 5,
                    { desc = "Turns down Battle.net friend requests and tells you who sent them." }),
                sharedQuests = option("toggle", "sharedQuests", "Shared Quests", 6,
                    { desc = "Turns down quests that group members share with you." }),
            }),
            trust = ns.Section("Let Through", 2, {
                help = { type = "description", order = 0,
                    name = "Everyone is turned down unless you let them through here (doesn't apply to Battle.net friend requests)." },
                trustFriends = trustOption("toggle", "trustFriends", "Friends", 1,
                    { desc = "Including Battle.net friends." }),
                trustGuild = trustOption("toggle", "trustGuild", "Guild Members", 2),
                trustCommunities = trustOption("toggle", "trustCommunities", "Community Members", 3),
            }),
        } },
    } }
end, "Apply")

-- True when the open quest was shared by a group member who isn't trusted.
function D:ShouldDeclineSharedQuest()
    if not (self:IsEnabled() and self.db.profile.sharedQuests) then return false end
    local ok, isPlayer = pcall(UnitIsPlayer, "questnpc")
    if not ok or IsSecret(isPlayer) or not isPlayer then return false end
    local name, realm = UnitName("questnpc")
    if IsSecret(name) or not name then return false end
    if not IsSecret(realm) and realm and realm ~= "" then name = name .. "-" .. realm end
    return not ns.IsTrusted(name, UnitGUID("questnpc"))
end

function D:BlocksSharedQuests()
    return self:IsEnabled() and self.db.profile.sharedQuests
end

-- Declines the first waiting join request when it's from a stranger.
function D:CheckJoinRequest()
    if not (self:IsEnabled() and self.db.profile.joinRequests) then return end
    local invite = GetNextPendingInviteConfirmation and GetNextPendingInviteConfirmation()
    if not invite or invite == self.answered then return end
    local _, name, guid = GetInviteConfirmationInfo(invite)
    if ns.IsTrusted(name, guid) then return end
    self.answered = invite
    RespondToInviteConfirmation(invite, false)
    StaticPopup_Hide("GROUP_INVITE_CONFIRMATION")
    HST:Print("Declined a request to group with " .. Who(name) .. ".")
end

-- On WoW Forever the game's Add Friend sends a character's friend request as a Battle.net invite too, at the "title"
-- level; those are friend requests in the game, not Battle.net friendships, and are left to you.
local TITLE_FRIEND = Enum and Enum.BattleNetFriendLevel and Enum.BattleNetFriendLevel.Title
function D:DeclineFriendRequests()
    if not (self:IsEnabled() and self.db.profile.friendRequests) then return end
    for i = (BNGetNumFriendInvites and BNGetNumFriendInvites() or 0), 1, -1 do
        local invite = C_BattleNet.GetFriendInviteInfo(i)
        if invite and invite.inviteID and not (TITLE_FRIEND and invite.friendLevel == TITLE_FRIEND) then
            BNDeclineFriendInvite(invite.inviteID)
            HST:Print("Declined a Battle.net friend request from " .. Who(invite.accountName) .. ".")
        end
    end
end

local function OnEvent(_, event, ...)
    local p = D.db.profile
    if (event == "DUEL_REQUESTED" or event == "DUEL_TO_THE_DEATH_REQUESTED") and p.duels then
        local name = ...
        if ns.IsTrusted(name) then return end
        CancelDuel()
        StaticPopup_Hide(event)
        HST:Print("Declined a " .. (event == "DUEL_REQUESTED" and "duel" or "duel to the death") .. " from " .. Who(name) .. ".")
    elseif event == "PARTY_INVITE_REQUEST" and p.partyInvites then
        local name, _, _, _, _, _, arg7, arg8 = ...
        local guid = arg8
        if not IsSecret(guid) and type(guid) ~= "string" then guid = arg7 end
        if not IsSecret(guid) and type(guid) ~= "string" then guid = nil end
        if ns.IsTrusted(name, guid) then return end
        DeclineGroup()
        StaticPopup_Hide("PARTY_INVITE")
        if LFGInvitePopup and StaticPopupSpecial_Hide then StaticPopupSpecial_Hide(LFGInvitePopup) end
        HST:Print("Declined a group invite from " .. Who(name) .. ".")
    elseif event == "GROUP_INVITE_CONFIRMATION" and p.joinRequests then
        D:CheckJoinRequest()
    elseif event == "PETITION_SHOW" and p.charters then
        local kind, _, _, _, originator, isOriginator = GetPetitionInfo()
        if kind ~= "guild" or isOriginator or ns.IsTrusted(originator) then return end
        ClosePetition()
        HST:Print("Declined a guild charter from " .. Who(originator) .. ".")
    elseif (event == "BN_FRIEND_INVITE_ADDED" or event == "BN_FRIEND_INVITE_LIST_INITIALIZED") and p.friendRequests then
        D:DeclineFriendRequests()
    elseif event == "QUEST_DETAIL" and p.sharedQuests then
        if not D:ShouldDeclineSharedQuest() then return end
        local name, surname = UnitName("questnpc")
        if not IsSecret(name) and name and not IsSecret(surname) then name = ns.FullName(name, surname) end
        DeclineQuest()
        HST:Print("Declined a quest shared by " .. Who(name) .. ".")
    end
end

-- Registers only the events for the decline types currently turned on.
function D:Apply()
    if not (self.events or self:IsEnabled()) then return end
    local f = self.events
    if f then
        f:UnregisterAllEvents()
    else
        f = CreateFrame("Frame")
        self.events = f
        f:SetScript("OnEvent", OnEvent)
    end
    if not self:IsEnabled() then return end
    local p = self.db.profile
    local function reg(ev) pcall(f.RegisterEvent, f, ev) end
    if p.duels then reg("DUEL_REQUESTED"); reg("DUEL_TO_THE_DEATH_REQUESTED") end
    if p.partyInvites then reg("PARTY_INVITE_REQUEST") end
    if p.joinRequests then
        reg("GROUP_INVITE_CONFIRMATION")
        self:CheckJoinRequest()
        if not self.joinHooked and UpdateInviteConfirmationDialogs then
            self.joinHooked = true
            hooksecurefunc("UpdateInviteConfirmationDialogs", function()
                if D:IsEnabled() and D.db.profile.joinRequests then
                    C_Timer.After(0, function() if D:IsEnabled() and D.db.profile.joinRequests then D:CheckJoinRequest() end end)
                end
            end)
        end
    end
    if p.charters then reg("PETITION_SHOW") end
    if p.friendRequests then
        reg("BN_FRIEND_INVITE_ADDED")
        reg("BN_FRIEND_INVITE_LIST_INITIALIZED")
        self:DeclineFriendRequests()
    end
    if p.sharedQuests then reg("QUEST_DETAIL") end
end

function D:OnEnable() self:Apply() end
function D:OnDisable() self:Apply() end

-- Retire the 6 old Auto-Decline tweaks into AutoDecline.
for oldKey, field in pairs({
    BlockDuels = "duels",
    BlockPartyInvites = "partyInvites",
    BlockJoinRequests = "joinRequests",
    DeclineCharters = "charters",
    BlockFriendRequests = "friendRequests",
    BlockSharedQuests = "sharedQuests",
}) do
    ns.Retire(oldKey, {
        into = "AutoDecline", enabledByDefault = false,
        adopt = function(_, write, wasOn)
            if wasOn then write[field] = true end
        end,
    })
end
