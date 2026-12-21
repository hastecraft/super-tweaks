-- Mail: remembers when mail holding items or gold expires on each of your characters and warns you at login, adds a
-- list of your characters (and recent recipients / Selling groups) beside the mail's To: field, and marks inbox mail
-- with gold/COD/items from strangers so Open All skips it.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret, Money = ns.IsSecret, ns.Money
local M = HST:NewFeature("MailHelper", {
    name = "Mail", category = "social", order = 6, command = "mail",
    summary = "Mail expiry warnings, alt recipient list and stranger gold guard.",
    examples = { "warnLogin", "altButton", "guard", "guardOpenAll" },
    description = "Warns at login when mail with items or gold is about to expire on any of your characters, adds a "
        .. "character picker beside the To: field, and marks gold or C.O.D. mail from strangers so Open All skips it.",
})
ns.MailHelper = M
M.RECENT = 8 -- recipients remembered per realm and faction
M.DAY = 86400

local GUARD_AVAILABLE = not (OpenAllMailMixin and not OpenAllMailMixin.ShouldSkipCurrentMail)
local ALERT = "Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew"
local WARN = { 1, 0.45, 0.2 }

M.defaults = {
    profile = {
        warnLogin = true, days = 3, altButton = true, recent = true, groups = true,
        guard = true, guardItems = false, guardCod = true, guardCharacters = true, guardFriends = true,
        guardGuild = true, guardCommunities = false, guardOpenAll = true, guardAnnounce = true,
    },
    -- Every character's details and mailbox, by character key ("Name - Realm"); recent recipients by realm and faction.
    global = { characters = {}, recent = {} },
}

M.info.pagePreview = false -- its preview shows in the tweak list, not on its settings page

-- Settings preview: the character list opens beside the To: field and an alt is picked from it; below, the login
-- warning.
local ALTS = { { "Hastebank", "WARRIOR", "12" }, { "Hastelock", "WARLOCK", "38" }, { "Hasteheals", "PRIEST", "60" } }
local PICK = 2
function M.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstMail
    if not v then
        v = {}
        frame.hstMail = v
        -- The To: field and the list open beside it.
        v.mail = CreateFrame("Frame", nil, frame)
        v.mail:SetSize(228, 58)
        local to = W.Text(v.mail, "GameFontNormalSmall")
        to:SetPoint("LEFT", v.mail, "TOPLEFT", 0, -11)
        to:SetText("To:")
        local field = W.Panel(v.mail, 96, 18)
        field:SetPoint("LEFT", to, "RIGHT", 6, 0)
        v.typed = W.Text(field, "GameFontHighlightSmall")
        v.typed:SetPoint("LEFT", 5, 0)
        v.typed:SetText(ALTS[PICK][1])
        v.arrow = W.Icon(v.mail, "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up", 20)
        v.arrow:SetPoint("LEFT", field, "RIGHT", 1, 0)
        v.menu = W.Panel(v.mail, 84, 58)
        v.menu:SetPoint("TOPLEFT", field, "TOPRIGHT", 24, 2)
        for i, alt in ipairs(ALTS) do
            local name = W.Text(v.menu, "GameFontHighlightSmall", { ns.ClassColor(alt[2]) })
            name:SetPoint("TOPLEFT", 7, -6 - (i - 1) * 16)
            name:SetText(alt[1])
            local level = W.Text(v.menu, "GameFontDisableSmall", nil, "RIGHT")
            level:SetPoint("TOPRIGHT", -6, -6 - (i - 1) * 16)
            level:SetText(alt[3])
        end
        v.hover = W.Fill(v.menu, { 0.3, 0.5, 1, 1 }, "ARTWORK", -1)
        v.hover:SetPoint("TOPLEFT", 3, -4 - (PICK - 1) * 16); v.hover:SetPoint("TOPRIGHT", -3, -4 - (PICK - 1) * 16)
        v.hover:SetHeight(15)
        local above = CreateFrame("Frame", nil, v.mail) -- the mouse, over the list
        above:SetAllPoints()
        above:SetFrameLevel(v.menu:GetFrameLevel() + 2)
        v.cursor = W.Icon(above, "Interface\\Cursor\\Point", 20, "OVERLAY")
        W.Column(frame, { v.mail, 10, W.ChatLine(frame, "Hastebank has 2 mails with items expiring in 1 day, 4 hours.") })
    end
    -- The mouse clicks the list's arrow, the list opens, it moves to an alt and clicks, and the name fills the field.
    W.Loop(frame, 4.6, function(t)
        local move = W.Ease(t, 0.7, 1.1)
        v.cursor:SetPoint("TOPLEFT", v.mail, "TOPLEFT", 128 + 62 * move, -10 - 18 * move)
        v.cursor:SetAlpha(1 - W.Ease(t, 1.7, 1.9))
        v.arrow:SetVertexColor(1, 1, 1 - 0.6 * W.Window(t, 0.3, 0.6, 0.1))
        v.menu:SetAlpha(W.Window(t, 0.45, 1.8, 0.15))
        v.hover:SetAlpha(t < 1.0 and 0 or 0.25 + 0.3 * W.Window(t, 1.35, 1.6, 0.1))
        v.typed:SetAlpha(W.Window(t, 1.6, 4.4, 0.15))
    end, 1.48)
end

function M:OnInitialize()
    self.db = HST.db:RegisterNamespace(self:GetName(), self.defaults)
    ns.OnProfile(self, "Apply")
end

function M:Apply()
    self:UpdateButton()
    self:GuardChanged()
end

-- Super Auction House's Selling tab, while that tweak is on and tells others its groups: GroupNames() lists their
-- names, and InGroup(name, itemID) says whether an item is in one.
local function Selling()
    local auctions = ns.SuperAuctionHouse
    local selling = auctions and auctions:IsEnabled() and not auctions.info.unavailable and auctions.Selling
    return selling and selling.GroupNames and selling.InGroup and selling or nil
end

ns.LazyOptions(M, function(self)
    local profile, option = ns.OptionsFor(self)
    local function others()
        local values = {}
        for key in pairs(self.db.global.characters) do
            if key ~= HST.charKey then values[key] = key end
        end
        return values
    end
    return { name = self.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            expiry = ns.Section("Expiring Mail", 1, {
                warnLogin = option("toggle", "warnLogin", "Login Warning", 1,
                    { desc = "Warns you at login when any of your characters has mail about to expire." }),
                days = option("range", "days", "Warn Within (days)", 2, { min = 1, max = 30, step = 1,
                    desc = "Mail stays in a mailbox for up to 30 days; cash on delivery mail for 3." }),
                check = { type = "execute", name = "Check Now", order = 3, func = function() self:Warn(true) end },
                note = { type = "description", order = 4,
                    name = "A character's mail is known once you've opened its mailbox, and updated each time you do." },
            }),
            recipients = ns.Section("Character List", 2, {
                altButton = ns.Option(profile, "toggle", "altButton", "Recipient Dropdown", 1,
                    { desc = "Adds a character picker button beside the mail To: field." },
                    function() self:UpdateButton() end),
                recent = option("toggle", "recent", "Recent Recipients", 2,
                    { desc = "Also lists the last " .. self.RECENT .. " other players you sent mail to.",
                      disabled = function() return not profile().altButton end }),
                groups = option("toggle", "groups", "Selling Groups", 3,
                    { desc = "Includes your Selling groups in the recipient list. Needs Super Auction House on.",
                      disabled = function() return not profile().altButton or not Selling() end }),
                forget = { type = "select", name = "Remove Character", order = 4,
                    desc = "Removes a deleted or renamed character from the list and the warnings. Logging in on it adds it again.",
                    values = others, disabled = function() return next(others()) == nil end,
                    confirm = function(_, key) return "Remove " .. key .. "?" end,
                    get = function() return nil end, set = function(_, key)
                        local entry = self.db.global.characters[key]
                        self.db.global.characters[key] = nil
                        if entry and ns.AltDashboard and ns.AltDashboard.db then
                            ns.AltDashboard:ForgetNamed(entry.name, entry.realm)
                        end
                    end },
            }),
            guard = ns.Section("Stranger Gold Guard", 3, {
                help = { type = "description", order = 0, name = GUARD_AVAILABLE
                    and "Marks inbox mail with gold from players you don't trust and makes Open All skip it. Click the mark to return it."
                    or "This client's Open All can't be told to leave mail." },
                guard = ns.Option(profile, "toggle", "guard", "Enable Gold Guard", 1,
                    { desc = "Marks stranger mail with gold and skips it during Open All.",
                      disabled = function() return not GUARD_AVAILABLE end },
                    function() self:GuardChanged() end),
                guardCod = ns.Option(profile, "toggle", "guardCod", "C.O.D. Mail", 2,
                    { desc = "Marks cash on delivery mail from untrusted senders.",
                      disabled = function() return not GUARD_AVAILABLE or not profile().guard end },
                    function() self:GuardChanged() end),
                guardItems = ns.Option(profile, "toggle", "guardItems", "Mail With Items", 3,
                    { disabled = function() return not GUARD_AVAILABLE or not profile().guard end },
                    function() self:GuardChanged() end),
                guardOpenAll = ns.Option(profile, "toggle", "guardOpenAll", "Skip in Open All", 4,
                    { desc = "Open All leaves marked mail untouched in your inbox.",
                      disabled = function() return not GUARD_AVAILABLE or not profile().guard end },
                    function() self:GuardChanged() end),
                guardAnnounce = ns.Option(profile, "toggle", "guardAnnounce", "Chat Summary", 5,
                    { desc = "Prints in chat how much marked mail Open All left behind.",
                      disabled = function() return not GUARD_AVAILABLE or not (profile().guard and profile().guardOpenAll) end },
                    function() self:GuardChanged() end),
                guardCharacters = ns.Option(profile, "toggle", "guardCharacters", "Trust Your Characters", 6,
                    { disabled = function() return not GUARD_AVAILABLE or not profile().guard end },
                    function() self:GuardChanged() end),
                guardFriends = ns.Option(profile, "toggle", "guardFriends", "Trust Friends", 7,
                    { desc = "Including Battle.net friends.",
                      disabled = function() return not GUARD_AVAILABLE or not profile().guard end },
                    function() self:GuardChanged() end),
                guardGuild = ns.Option(profile, "toggle", "guardGuild", "Trust Guild Members", 8,
                    { disabled = function() return not GUARD_AVAILABLE or not profile().guard end },
                    function() self:GuardChanged() end),
                guardCommunities = ns.Option(profile, "toggle", "guardCommunities", "Trust Communities", 9,
                    { disabled = function() return not GUARD_AVAILABLE or not profile().guard end },
                    function() self:GuardChanged() end),
            }),
        } },
    } }
end)

---------------------------------------------------------------------------
-- Characters
---------------------------------------------------------------------------
-- This character's entry, brought up to date, or nil while its name isn't known yet. On WoW Forever its name is
-- "First Surname", as the To: field takes it. Entries from before this addon knew surnames ("First - Realm", shared by
-- every character with that first name) are dropped there; each character adds itself again when it logs in.
function M:Me()
    HST:EnsureCharacterKey()
    local key = HST.charKey
    if not key then return nil end
    local characters = self.db.global.characters
    if ns.RegionalNames() and not self.droppedShared then
        self.droppedShared = true
        for old in pairs(characters) do
            if old:find(" - ", 1, true) then characters[old] = nil end
        end
    end
    local me = characters[key] or {}
    characters[key] = me
    local _, class = UnitClass("player")
    me.name, me.faction = ns.PlayerName() or UnitName("player"), UnitFactionGroup("player")
    me.class, me.level = class, UnitLevel("player")
    -- The game answers with an empty name until it knows the realm (right after login, on a loading screen). That
    -- is no name at all: what it already had is better than a store nothing looks in again. On WoW Forever the realm
    -- it names changes with the shard (and is often empty), so there it's the ruleset (ns.RealmName), marked `rules`.
    local regional = ns.RegionalNames()
    local realm
    if regional then realm = ns.RealmName() else realm = GetRealmName() end
    if type(realm) == "string" and realm ~= "" then
        -- A ruleset is told from the shard's own name: while the game can't name the ruleset, ns.RealmName gives the
        -- shard's, which mustn't be marked as a ruleset or its recipients would never move on to the real one. Worked
        -- out once per realm.
        if regional and realm ~= self.rulesFor then
            local shardName = GetNormalizedRealmName()
            self.rulesFor = realm
            self.rulesWere = IsSecret(shardName) or type(shardName) ~= "string" or shardName == "" or realm ~= shardName
        end
        local rules = regional and self.rulesWere or nil
        local was = not me.rules and me.realm
        me.realm, me.rules = realm, rules or nil
        -- Recipients saved under the shard this character was last on are this ruleset's: they join its list, after
        -- the ones it already has, each name once.
        local recent = self.db.global.recent
        local shard = rules and type(was) == "string" and was ~= "" and was ~= realm and recent[was .. "|" .. (me.faction or "")]
        if shard then
            local scope = realm .. "|" .. (me.faction or "")
            local list = recent[scope] or {}
            for _, name in ipairs(shard) do
                local seen
                for _, had in ipairs(list) do
                    if ns.NameKey(had) == ns.NameKey(name) then seen = true; break end
                end
                if not seen then list[#list + 1] = name end
            end
            while #list > self.RECENT do table.remove(list) end
            recent[scope], recent[was .. "|" .. (me.faction or "")] = list, nil
        end
        -- A session that ran before the game could name the realm saved its recipients under no realm at all:
        -- they are this realm's and this faction's, and come back under the name it has now.
        local nameless = recent["|" .. (me.faction or "")]
        local scope = realm .. "|" .. (me.faction or "")
        -- Every realm wrote to that one nameless store, so it is only this realm's when no character of yours is
        -- saved on another: otherwise its recipients belong to whichever realm you played then, and are left
        -- alone rather than handed to the first character who logs in.
        local elsewhere
        for _, character in pairs(characters) do
            local theirs = character.realm
            if type(theirs) == "string" and theirs ~= "" and theirs ~= realm then elsewhere = true; break end
        end
        if nameless and not elsewhere then
            local list = recent[scope] or {}
            for _, name in ipairs(nameless) do
                local seen
                for _, had in ipairs(list) do
                    if ns.NameKey(had) == ns.NameKey(name) then seen = true; break end
                end
                if not seen then list[#list + 1] = name end
            end
            while #list > self.RECENT do table.remove(list) end
            recent[scope], recent["|" .. (me.faction or "")] = list, nil
        end
    end
    return me, key
end

-- Your other characters that can get your mail (same realm and faction), sorted by name. On WoW Forever a character
-- not seen since its realm was a shard's (not `rules`) is listed until it logs in and says which ruleset it's on.
function M:Alts()
    local me = self:Me()
    local list = {}
    if not me then return list end
    local regional = ns.RegionalNames()
    for _, character in pairs(self.db.global.characters) do
        if character ~= me and character.name and character.faction == me.faction
            and (character.realm == me.realm or (regional and not character.rules)) then
            list[#list + 1] = character
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

-- Where the recipients you've mailed are kept: per realm and faction. Nil while the game can't name the realm.
local function Scope(me)
    local realm = me and me.realm
    if type(realm) ~= "string" or realm == "" then return nil end
    return realm .. "|" .. (me.faction or "")
end

-- Remembers a recipient you mailed (not one of your characters), most recent first.
function M:AddRecent(name)
    local me = self:Me()
    if not me or type(name) ~= "string" then return end
    name = ns.Trim(name)
    if name == "" then return end
    -- "First Surname" and "First-Surname" are the same character.
    local key = ns.NameKey(name)
    for _, alt in ipairs(self:Alts()) do if ns.NameKey(alt.name) == key then return end end
    local scope = Scope(me)
    if not scope then return end
    local list = self.db.global.recent[scope] or {}
    for i = #list, 1, -1 do if ns.NameKey(list[i]) == key then table.remove(list, i) end end
    table.insert(list, 1, name)
    while #list > self.RECENT do table.remove(list) end
    self.db.global.recent[scope] = list
end

function M:Recent()
    local scope = Scope(self:Me())
    return scope and self.db.global.recent[scope] or {}
end

---------------------------------------------------------------------------
-- Expiring mail
---------------------------------------------------------------------------
-- Records when this character's mail holding items or gold expires. The inbox shows at most 50 mails; the rest are
-- counted as not seen. The saved tables are used again (the inbox updates many times at a mailbox).
function M:ScanInbox()
    local me = self:Me()
    if not me then return end
    local shown, total = GetInboxNumItems()
    local mail = me.mail or {}
    local now, times = time(), mail.times or {}
    wipe(times)
    for i = 1, shown or 0 do
        local _, _, _, _, money, _, daysLeft, itemCount = GetInboxHeaderInfo(i)
        if type(daysLeft) == "number" and ((money or 0) > 0 or (itemCount or 0) > 0) then
            times[#times + 1] = now + math.floor(daysLeft * self.DAY)
        end
    end
    table.sort(times)
    mail.times, mail.unseen = times, math.max(0, (total or 0) - (shown or 0))
    me.mail = mail
    me.mailCount = total or shown or 0
    me.soonest = times[1]
    me.mailUpdated = now
end

local function Plural(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

-- "2 days, 4 hours", "3 hours", "20 minutes".
function M.Duration(seconds)
    local days, hours = math.floor(seconds / M.DAY), math.floor(seconds % M.DAY / 3600)
    if days > 0 then return Plural(days, "day") .. (hours > 0 and ", " .. Plural(hours, "hour") or "") end
    if hours > 0 then return Plural(hours, "hour") end
    return Plural(math.max(1, math.floor(seconds / 60)), "minute")
end

-- Characters with mail expiring within the warning window: { character, count, first (seconds left) }, soonest first.
function M:Expiring()
    local now, window, list = time(), self.db.profile.days * self.DAY, {}
    for _, character in pairs(self.db.global.characters) do
        local count, first = 0, nil
        for _, expires in ipairs(character.mail and character.mail.times or {}) do
            local left = expires - now
            if left > 0 and left <= window then
                count = count + 1
                first = first or left
            end
        end
        if count > 0 then list[#list + 1] = { character = character, count = count, first = first } end
    end
    table.sort(list, function(a, b) return a.first < b.first end)
    return list
end

-- Prints the characters with mail expiring soon, and those whose full inbox hides mail whose expiry isn't known;
-- `always` also says when there's nothing to report.
function M:Warn(always)
    local me = self:Me()
    -- The realm is only named where it differs from this character's, and only when it is known at all. On WoW Forever
    -- the whole name says who it is.
    local regional = ns.RegionalNames()
    local function who(c)
        local other = not regional and c.realm and c.realm ~= "" and me and c.realm ~= me.realm and c.realm
        return c.name .. (other and ("-" .. other) or "")
    end
    local said = false
    for _, entry in ipairs(self:Expiring()) do
        HST:Print(string.format("%s has %s with items or gold expiring in %s.", who(entry.character),
            entry.count == 1 and "a mail" or entry.count .. " mails", self.Duration(entry.first)))
        said = true
    end
    local full = {}
    for _, c in pairs(self.db.global.characters) do
        if c.name and c.mail and (c.mail.unseen or 0) > 0 then full[#full + 1] = c end
    end
    table.sort(full, function(a, b) return a.name < b.name end)
    for _, c in ipairs(full) do
        HST:Print(string.format("%s has %s than its inbox can show; take some out to see when they expire.", who(c), Plural(c.mail.unseen, "more mail")))
        said = true
    end
    if always and not said then
        HST:Print("No mail with items or gold expires in the next " .. Plural(self.db.profile.days, "day") .. " on your characters.")
    end
end
-- /hst mail check lists mail expiring soon, as Check now does; /hst mail on its own opens the settings.
HST.commands.mail = function(text)
    if (text or ""):lower():match("^%s*check") then return M:Warn(true) end
    HST:OpenSettings("MailHelper")
end

---------------------------------------------------------------------------
-- Character list beside the To: field
---------------------------------------------------------------------------
local function Colored(character)
    if not character.class then return character.name end
    return ns.ClassCode(character.class) .. character.name .. "|r"
end

-- Puts a name in the To: field and moves on to the subject.
function M:Fill(name)
    SendMailNameEditBox:SetText(name)
    if SendMailSubjectEditBox then SendMailSubjectEditBox:SetFocus() end
end

function M:BuildMenu(root)
    root:CreateTitle("Your characters")
    local alts = self:Alts()
    for _, alt in ipairs(alts) do
        root:CreateButton(Colored(alt) .. "  |cff808080" .. (alt.level or "") .. "|r", function() self:Fill(alt.name) end)
    end
    if #alts == 0 then root:CreateTitle("|cff808080Log in on your other characters to list them.|r") end
    local recent = self.db.profile.recent and self:Recent() or {}
    if #recent > 0 then
        root:CreateDivider()
        root:CreateTitle("Recently mailed")
        for _, name in ipairs(recent) do root:CreateButton(name, function() self:Fill(name) end) end
    end
    if self.db.profile.groups then self:AddGroups(root, alts, recent) end
end

---------------------------------------------------------------------------
-- Selling groups in the list: a group's items in your bags go in the letter, for the character picked under it.
-- Only the letter is filled: sending it is your click on Send.
---------------------------------------------------------------------------
-- A stack the game can mail from your bags: not soulbound, and not locked (in a trade, or already in the letter).
local function Mailable(info) return info and info.itemID and not info.isBound and not info.isLocked end

-- How many stacks of each Selling group your bags hold, by group name.
local function GroupStacks(selling, names)
    local stacks = {}
    for bag = 0, ns.VendorSale.LastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if Mailable(info) then
                for _, name in ipairs(names) do
                    if selling.InGroup(name, info.itemID) then stacks[name] = (stacks[name] or 0) + 1 end
                end
            end
        end
    end
    return stacks
end

-- Adds the groups with something to mail, each opening onto who can get it: the name in the To: field, your
-- characters and, when listed, the people you mailed recently. With nobody to list, picking the group fills the
-- letter and leaves the To: field to you. A group whose rules name a character (Super Auction House's "Mail to")
-- goes to that character at once.
function M:AddGroups(root, alts, recent)
    local selling = Selling()
    local names = selling and selling.GroupNames()
    if type(names) ~= "table" or #names == 0 then return end
    local stacks, titled = GroupStacks(selling, names), false
    local typed = ns.Trim(SendMailNameEditBox:GetText() or "")
    local typedKey = typed ~= "" and ns.NameKey(typed)
    for _, alt in ipairs(alts) do if ns.NameKey(alt.name) == typedKey then typedKey = nil end end
    for _, name in ipairs(recent) do if ns.NameKey(name) == typedKey then typedKey = nil end end
    for _, group in ipairs(names) do
        if stacks[group] then
            if not titled then
                titled = true
                root:CreateDivider()
                root:CreateTitle("Send a Selling group")
            end
            local label = group .. "  |cff808080" .. stacks[group] .. "|r"
            local to = selling.MailTo and selling.MailTo(group)
            if to then
                root:CreateButton(group .. " to " .. to .. "  |cff808080" .. stacks[group] .. "|r",
                    function() self:AttachGroup(group, to) end)
            elseif not typedKey and #alts == 0 and #recent == 0 then
                root:CreateButton(label, function() self:AttachGroup(group) end)
            else
                local entry = root:CreateButton(label)
                if typedKey then entry:CreateButton(typed, function() self:AttachGroup(group, typed) end) end
                for _, alt in ipairs(alts) do
                    entry:CreateButton(Colored(alt), function() self:AttachGroup(group, alt.name) end)
                end
                for _, name in ipairs(recent) do entry:CreateButton(name, function() self:AttachGroup(group, name) end) end
            end
        end
    end
end

-- Puts a Selling group's stacks from your bags in the letter's free places, names the letter after the group when it
-- has no subject, and addresses it to `name` when one was picked. A stack the game won't mail goes back to its slot.
function M:AttachGroup(group, name)
    local selling = Selling()
    if not (selling and self.atMailbox and ClickSendMailItemButton and HasSendMailItem) then return end
    ClearCursor()
    local subject = SendMailSubjectEditBox
    local titled = subject and subject:GetText() == ""
    if titled then subject:SetText(group) end
    local places, place, attached, left = ATTACHMENTS_MAX_SEND or 12, 1, 0, 0
    for bag = 0, ns.VendorSale.LastBag() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if Mailable(info) and selling.InGroup(group, info.itemID) then
                while place <= places and HasSendMailItem(place) do place = place + 1 end
                if place > places then
                    left = left + 1
                else
                    C_Container.PickupContainerItem(bag, slot)
                    local kind, held = GetCursorInfo()
                    if kind == "item" and held == info.itemID then ClickSendMailItemButton(place) end
                    if GetCursorInfo() then
                        ClearCursor()
                    elseif kind == "item" then
                        attached, place = attached + 1, place + 1
                    end
                end
            end
        end
    end
    if attached == 0 and titled then subject:SetText("") end
    if name then self:Fill(name) end
    if attached == 0 then
        HST:Print(left > 0 and "The letter is full. Send it, then pick the group again."
            or string.format("Nothing in %s could be attached.", group))
    elseif left > 0 then
        HST:Print(string.format("%d more from %s didn't fit. Send this letter, then pick the group again.", left, group))
    end
end

-- Shows or hides the button beside the To: field. It is made the first time it's wanted at a mailbox: most sessions
-- never visit one.
function M:UpdateButton()
    local show = self:IsEnabled() and self.db.profile.altButton
    local atMailbox = self.atMailbox or (MailFrame and MailFrame:IsShown())
    if show and atMailbox and not self.button and SendMailNameEditBox and MenuUtil and MenuUtil.CreateContextMenu then
        local b = CreateFrame("Button", "HastesSuperTweaksMailAlts", SendMailNameEditBox)
        b:SetSize(24, 24)
        b:SetPoint("LEFT", SendMailNameEditBox, "RIGHT", 0, 0)
        b:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
        b:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Down")
        b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
        b:SetScript("OnClick", function(button) MenuUtil.CreateContextMenu(button, function(_, root) self:BuildMenu(root) end) end)
        b:SetScript("OnEnter", function(button) ns.Widgets.ShowTooltip(button, "Your characters", "Pick who to send this to.") end)
        b:SetScript("OnLeave", function(button) ns.Widgets.HideTooltip(button) end)
        self.button = b
    end
    if self.button then self.button:SetShown(show and true or false) end
end

-- The recipient of the mail being sent, remembered once it goes out. Hooks can't be removed; this one checks the
-- module state.
if SendMail then
    hooksecurefunc("SendMail", function(recipient) if M:IsEnabled() then M.sending = recipient end end)
end

-- The inbox updates many times in a row at a mailbox (once for each letter taken): it's read once, a moment after
-- the first of them, by one timer. A read still waiting when the mailbox closes is done then.
local SCAN_AFTER = 0.3
local scanQueued = false
local function ScanQueued()
    scanQueued = false
    if M:IsEnabled() and M.atMailbox then M:ScanInbox() end
end

---------------------------------------------------------------------------
-- Stranger Gold Guard: marks inbox mail with gold/COD/items from untrusted players and makes Open All skip it.
---------------------------------------------------------------------------
local guardTrusted = {}
local guardMarks = {}
local guardLeft = {}

local function GuardRealm(realm) return realm and (realm:gsub("[%s%-']", ""):lower()) or nil end

local function GuardOwnCharacter(sender)
    local characters = M.db and M.db.global.characters
    if not characters then return false end
    if ns.RegionalNames() then
        local key = ns.NameKey(sender)
        for _, character in pairs(characters) do
            if character.name and ns.NameKey(character.name) == key then return true end
        end
        return false
    end
    local name, realm = sender:match("^([^%-]+)%-(.+)$")
    local here = GetRealmName()
    if type(here) ~= "string" or here == "" then here = nil end
    name, realm = name or sender, GuardRealm(realm) or GuardRealm(here)
    for _, character in pairs(characters) do
        if character.name == name and (not realm or GuardRealm(character.realm) == realm) then return true end
    end
    return false
end

function M:GuardActive()
    return GUARD_AVAILABLE and self:IsEnabled() and self.db.profile.guard
end

function M:GuardTrusted(sender)
    local known = guardTrusted[sender]
    if known ~= nil then return known end
    local p = self.db.profile
    known = (p.guardCharacters and GuardOwnCharacter(sender))
        or ns.IsFrom(sender, nil, p.guardFriends, p.guardGuild, p.guardCommunities)
    guardTrusted[sender] = known and true or false
    return known
end

function M:GuardFlag(index)
    local _, _, sender, _, money, cod, _, items, _, returned, _, canReply, isGM = GetInboxHeaderInfo(index)
    if isGM or returned or not canReply then return nil end
    local p, why = self.db.profile, nil
    if (money or 0) > 0 then why = "gold"
    elseif p.guardCod and (cod or 0) > 0 then why = "cash on delivery"
    elseif p.guardItems and (items or 0) > 0 then why = "items" end
    if not why then return nil end
    if IsSecret(sender) or not sender or sender == "" then return why, nil, money end
    if self:GuardTrusted(sender) then return nil end
    return why, sender, money
end

local function GuardAttachments(index)
    local list = ""
    for slot = 1, ATTACHMENTS_MAX_RECEIVE or 16 do
        if HasInboxItem(index, slot) then
            local _, id, _, count = GetInboxItem(index, slot)
            list = list .. slot .. ":" .. tostring(id) .. "x" .. tostring(count) .. ","
        end
    end
    return list
end
local function GuardSignature(index)
    local _, _, sender, subject, money, cod, _, items = GetInboxHeaderInfo(index)
    local count, total = GetInboxNumItems()
    return { index = index, count = count, total = total, sender = sender, subject = subject, money = money, cod = cod,
        items = items, attachments = GuardAttachments(index) }
end
local function GuardMatches(index, mail)
    local _, _, sender, subject, money, cod, _, items = GetInboxHeaderInfo(index)
    return sender == mail.sender and subject == mail.subject and money == mail.money and cod == mail.cod
        and items == mail.items and GuardAttachments(index) == mail.attachments
end
local function GuardFind(mail)
    local count, total = GetInboxNumItems()
    if count == mail.count and total == mail.total and mail.index <= count and GuardMatches(mail.index, mail) then
        return mail.index
    end
    local found
    for index = 1, count do
        if GuardMatches(index, mail) then
            if found then return nil, true end
            found = index
        end
    end
    return found
end

function M:GuardReturn(mail)
    local index, alike = GuardFind(mail)
    if alike then return HST:Print("Your inbox changed and holds more than one mail like that one; click its mark again.") end
    if not index then return HST:Print("That mail isn't in your inbox anymore.") end
    if InboxItemCanDelete(index) then return HST:Print("That mail can't be returned; it would be deleted instead.") end
    if OpenMailFrame and OpenMailFrame:IsShown() and InboxFrame.openMailID == index then HideUIPanel(OpenMailFrame) end
    ReturnInboxItem(index)
    HST:Print("Returned the mail from " .. (mail.sender or "someone") .. " to its sender.")
end

local function OnGuardEnter(mark)
    local why, sender, money = M:GuardFlag(mark.index)
    if not why then return end
    GameTooltip:SetOwner(mark, "ANCHOR_RIGHT")
    GameTooltip:SetText("Stranger Gold Guard", 1, 1, 1)
    local who = sender and (sender .. " isn't") or "The sender isn't"
    local what = why == "gold" and (Money(money) .. " in gold") or why == "items" and "items" or "a cash on delivery charge"
    GameTooltip:AddLine("This mail has " .. what .. ". " .. who .. " your character, friend or guildmate.", 1, 0.82, 0, true)
    if M.db.profile.guardOpenAll then GameTooltip:AddLine("Open All leaves it.", 0.8, 0.8, 0.8, true) end
    GameTooltip:AddLine(InboxItemCanDelete(mark.index) and "It can't be returned." or "Click to send it back.", 0.8, 0.8, 0.8, true)
    GameTooltip:Show()
end

local function OnGuardClick(mark)
    local index = mark.index
    if not (index and M:GuardFlag(index)) or InboxItemCanDelete(index) then return end
    local mail = GuardSignature(index)
    StaticPopup_Show("HASTES_SUPER_TWEAKS_CONFIRM", "Return the mail from " .. (mail.sender or "this player")
        .. " to its sender, with everything in it?", nil, function() M:GuardReturn(mail) end)
end

local function GuardMark(row)
    local mark = guardMarks[row]
    if mark then return mark end
    local button = _G["MailItem" .. row .. "Button"]
    mark = CreateFrame("Button", nil, button)
    mark:SetSize(18, 18)
    mark:SetPoint("CENTER", button, "BOTTOMRIGHT", -3, 3)
    mark:SetFrameLevel(button:GetFrameLevel() + 5)
    mark.icon = mark:CreateTexture(nil, "OVERLAY")
    mark.icon:SetAllPoints()
    mark.icon:SetTexture(ALERT)
    mark:SetScript("OnEnter", OnGuardEnter)
    mark:SetScript("OnLeave", function(self) ns.Widgets.HideTooltip(self) end)
    mark:SetScript("OnClick", OnGuardClick)
    guardMarks[row] = mark
    return mark
end

function M:MarkRows()
    if not self:GuardActive() then
        for _, mark in pairs(guardMarks) do mark:Hide() end
        return
    end
    for row = 1, INBOXITEMS_TO_DISPLAY or 7 do
        local button = _G["MailItem" .. row .. "Button"]
        local why = button and button:IsShown() and button.index and self:GuardFlag(button.index)
        if why then
            local mark = GuardMark(row)
            mark.index = button.index
            mark:Show()
            local sender = _G["MailItem" .. row .. "Sender"]
            if sender then sender:SetTextColor(WARN[1], WARN[2], WARN[3]) end
        elseif guardMarks[row] then
            guardMarks[row]:Hide()
        end
    end
end

function M:HookGuardOpenAll()
    local button = OpenAllMail
    if self.openAllHooked or not (button and button.ShouldSkipCurrentMail and button.StopOpening) then return end
    self.openAllHooked = true
    local skip = button.ShouldSkipCurrentMail
    button.ShouldSkipCurrentMail = function(opening, ...)
        if M:GuardActive() and M.db.profile.guardOpenAll and opening.mailIndex then
            local why, sender, money = M:GuardFlag(opening.mailIndex)
            if why then
                local _, _, _, subject = GetInboxHeaderInfo(opening.mailIndex)
                guardLeft[tostring(sender) .. "\1" .. tostring(subject) .. "\1" .. tostring(money)] = true
                return true
            end
        end
        return skip(opening, ...)
    end
    hooksecurefunc(button, "StopOpening", function()
        local count = 0
        for _ in pairs(guardLeft) do count = count + 1 end
        wipe(guardLeft)
        if count > 0 and M:GuardActive() and M.db.profile.guardAnnounce then
            HST:Print(string.format("Open All left %d marked %s from players you don't know.", count,
                count == 1 and "mail" or "mails"))
        end
    end)
end

function M:OnGuardMailOpened()
    local index = InboxFrame and InboxFrame.openMailID
    if not (self:GuardActive() and index and index > 0) then return end
    local why, sender = self:GuardFlag(index)
    if not why then return end
    local key = tostring(sender) .. "\1" .. tostring(select(4, GetInboxHeaderInfo(index)))
    self.guardTold = self.guardTold or {}
    if self.guardTold[key] then return end
    self.guardTold[key] = true
    HST:Print((sender or "The sender") .. " isn't your character, friend or guildmate. To be safe, leave what's in "
        .. "the mail and send it back with Return.")
end

function M:GuardHook()
    if not GUARD_AVAILABLE or self.guardHooked or not (InboxFrame and InboxFrame.Update) then return end
    self.guardHooked = true
    hooksecurefunc(InboxFrame, "Update", function() M:MarkRows() end)
    if OpenMailFrame and OpenMailFrame.Update then
        hooksecurefunc(OpenMailFrame, "Update", function() M:OnGuardMailOpened() end)
    end
    self:HookGuardOpenAll()
end

function M:GuardChanged()
    wipe(guardTrusted)
    if self:GuardActive() then self:GuardHook() end
    if self.guardHooked and InboxFrame and InboxFrame:IsVisible() then InboxFrame:Update() end
end

ns.Listen(M, { "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP", "MAIL_SHOW", "MAIL_INBOX_UPDATE", "MAIL_CLOSED", "MAIL_SEND_SUCCESS", "MAIL_FAILED" },
    function(self, event, ...)
        if event == "PLAYER_ENTERING_WORLD" then
            local initialLogin = ...
            self:Me()
            -- A few seconds in, so the warning isn't lost among the login messages.
            if initialLogin and self.db.profile.warnLogin then
                C_Timer.After(6, function() if self:IsEnabled() and self.db.profile.warnLogin then self:Warn() end end)
            end
        elseif event == "PLAYER_LEVEL_UP" then
            local me = self:Me()
            if me then me.level = (...) or me.level end
        elseif event == "MAIL_SHOW" then
            wipe(guardTrusted)
            self.atMailbox = true
            self:Me()
            self:UpdateButton()
            if self:GuardActive() then self:GuardHook() end
        elseif event == "MAIL_CLOSED" then
            wipe(guardTrusted)
            if scanQueued and self.atMailbox then self:ScanInbox() end
            self.atMailbox = false
        elseif event == "MAIL_INBOX_UPDATE" then
            if self.atMailbox and not scanQueued then
                scanQueued = true
                C_Timer.After(SCAN_AFTER, ScanQueued)
            end
        elseif event == "MAIL_SEND_SUCCESS" then
            if self.sending then self:AddRecent(self.sending) end
            self.sending = nil
        elseif event == "MAIL_FAILED" then
            self.sending = nil
        end
    end)
-- Whether you're at a mailbox is read again, as MAIL_SHOW and MAIL_CLOSED went unheard while it was off.
function M:OnListen()
    self.atMailbox = MailFrame and MailFrame:IsShown() or false
    self:Apply()
end
function M:OnUnlisten() self.sending, self.atMailbox = nil, false; self:Apply() end

HST.commands.mailguard = function() HST:OpenSettings("MailHelper") end

-- Mail Gold Guard, folded in.
ns.Retire("MailGuard", {
    into = "MailHelper", enabledByDefault = true,
    defaults = { items = false, cod = true, characters = true, friends = true, guild = true, communities = false,
        openAll = true, announce = true },
    adopt = function(read, write, wasOn, _, hostWasOn)
        if wasOn then
            write.guard = true
            if read("items") then write.guardItems = true end
            if not read("cod") then write.guardCod = false end
            if not read("characters") then write.guardCharacters = false end
            if not read("friends") then write.guardFriends = false end
            if not read("guild") then write.guardGuild = false end
            if read("communities") then write.guardCommunities = true end
            if not read("openAll") then write.guardOpenAll = false end
            if not read("announce") then write.guardAnnounce = false end
            if not hostWasOn then write.warnLogin, write.altButton = false, false end
        elseif hostWasOn then
            write.guard = false
        end
    end,
})
