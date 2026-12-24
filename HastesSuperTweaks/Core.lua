-- Haste's Super Tweaks: opinionated and highly optimized quality-of-life tweaks for WoW Forever in one neat package.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = LibStub("AceAddon-3.0"):NewAddon(ADDON, "AceConsole-3.0")
_G.HastesSuperTweaks = HST
ns.HST = HST
HST.title = "Haste's Super Tweaks"
HST.LSM = LibStub("LibSharedMedia-3.0")
HST.version = C_AddOns.GetAddOnMetadata(ADDON, "Version") or ""
local IsLoaded = C_AddOns.IsAddOnLoaded
-- Whether another addon is loaded.
function ns.AddOnLoaded(name) return IsLoaded(name) == true end
local UNKNOWN_NAME = UNKNOWNOBJECT

-- Sidebar order of the module categories.
HST.categories = {
    { key = "leveling", name = "Leveling" },
    { key = "quests", name = "Quests" },
    { key = "combat", name = "Combat" },
    { key = "gear", name = "Gear & Bags" },
    { key = "loot", name = "Loot & Vendors" },
    { key = "pvp", name = "Dungeons & PvP" },
    { key = "social", name = "Social, Mail & Invites" },
    { key = "interface", name = "Interface & Sound" },
}
-- Module on/off states are account-wide; module settings live in profiles.
HST.defaults = { global = { modules = { ["*"] = true } } }

-- A chat window by its number, and its name, while it's open (shown, or a tab docked with the others); never the
-- combat log.
local function ChatWindow(index)
    if not (index and GetChatWindowInfo) then return nil end
    local name, _, _, _, _, _, shown, _, docked = GetChatWindowInfo(index)
    local frame = _G["ChatFrame" .. index]
    if not (frame and name and name ~= "" and (shown or docked)) then return nil end
    if IsCombatLog and IsCombatLog(frame) then return nil end
    return frame, name
end

-- Chat output for the addon and its modules, prefixed with "HST", in the chat window chosen for it (the
-- default one when that's closed).
local CHAT_PREFIX = "|cffffcc66HST:|r "
ns.CHAT_PREFIX = CHAT_PREFIX
function HST:Print(text, ...)
    text = tostring(text)
    for i = 1, select("#", ...) do text = text .. " " .. tostring((select(i, ...))) end
    local frame = self.db and ChatWindow(self.db.global.chatFrame) or DEFAULT_CHAT_FRAME
    frame:AddMessage(CHAT_PREFIX .. text)
end

-- Registers a feature module. info: name, category, order, summary (one short line for the settings list), description,
-- and optionally examples (keys of settings the settings window shows as a sample),
-- options (function returning an options group), preview (function drawing into a frame), icon (shown
-- when there is no preview) and enabledByDefault (false to start off).
function HST:NewFeature(key, info, ...)
    local module = self:NewModule(key, ...)
    info.key = key
    module.info = info
    self.featureList = nil
    if info.enabledByDefault == false then self.defaults.global.modules[key] = false end
    return module
end

-- Feature modules in settings order. Modules register at load, so the sorted list is kept; don't modify it.
function HST:Features()
    if self.featureList then return self.featureList end
    local list = {}
    for _, module in self:IterateModules() do
        if module.info then list[#list + 1] = module end
    end
    local rank = {}
    for i, category in ipairs(self.categories) do rank[category.key] = i end
    table.sort(list, function(a, b)
        local ca, cb = rank[a.info.category] or 99, rank[b.info.category] or 99
        if ca ~= cb then return ca < cb end
        if (a.info.order or 99) ~= (b.info.order or 99) then return (a.info.order or 99) < (b.info.order or 99) end
        return a.info.name < b.info.name
    end)
    self.featureList = list
    return list
end

function HST:SetFeatureEnabled(key, enabled, batch)
    local module = self:GetModule(key)
    if module.info.unavailable then return end
    self.db.global.modules[key] = enabled
    if enabled then module:Enable() else module:Disable() end
    if not batch then self:RefreshSettings() end
end

-- Starting points the settings window's cog offers: tweaks to turn on (on), or every tweak off (allOff).
HST.startingPoints = {
    { name = "Add Leveling Set", tip = "Also turns on the tweaks that save time while leveling:",
        on = { "AutoQuests", "SellClutter", "AutoRepair", "LootWindow", "SpellRanks", "BagTweaks" } },
    { name = "Start with all off", allOff = true, confirm = "Turn every tweak off?" },
}

-- A starting point's description: its tip, and the tweaks it turns on that this client can use.
function HST:StartingPointTip(point)
    if not point.on then return point.tip end
    local names = {}
    for _, key in ipairs(point.on) do
        local module = self:GetModule(key, true)
        if module and not module.info.unavailable then names[#names + 1] = module.info.name end
    end
    return point.tip .. " " .. table.concat(names, ", ") .. "."
end

-- Applies a starting point and says in chat what it changed.
function HST:ApplyStartingPoint(point)
    local changed, wanted = {}, {}
    for _, key in ipairs(point.on or {}) do wanted[key] = true end
    for _, module in ipairs(self:Features()) do
        local key = module:GetName()
        local want
        if point.allOff then want = false else want = wanted[key] end
        if want ~= nil and want ~= module:IsEnabled() and not module.info.unavailable then
            self:SetFeatureEnabled(key, want, true)
            changed[#changed + 1] = module.info.name
        end
    end
    self:RefreshSettings()
    if point.allOff then
        self:Print("Every tweak is off. Turn on the ones you want with /hst.")
    elseif #changed > 0 then
        self:Print("Turned on " .. table.concat(changed, ", ") .. ".")
    end
end

-- How many tweaks are on, of those this client can use.
function HST:CountEnabled()
    local on, total = 0, 0
    for _, module in ipairs(self:Features()) do
        if not module.info.unavailable then
            total = total + 1
            if module:IsEnabled() then on = on + 1 end
        end
    end
    return on, total
end

-- The first time this account logs in with the addon, the setup wizard opens a moment after the world appears. An
-- account that had the addon before sees what's new in this release instead, once (global.whatsNewSeen holds the
-- release it saw, HST.whatsNewRelease from Settings/Welcome.lua); a new account starts on this release, so it never
-- does.
function HST:Introduce()
    local global = self.db.global
    local release = self.whatsNewRelease
    if not global.introduced then
        global.whatsNewSeen = release
        C_Timer.After(2.5, function() self:ShowWelcome(true) end)
    elseif release and global.whatsNewSeen ~= release then
        C_Timer.After(2.5, function() self:ShowWhatsNew(true) end)
    end
end

-- Opens what's new in this release (Settings/Welcome.lua), at once or, with a fight under way, when it ends. auto: it
-- opened by itself after the update, which counts as seen once it has shown; should it fail to, one chat line says
-- where to find it.
function HST:ShowWhatsNew(auto)
    auto = auto == true or self.whatsNewDue == "auto"
    if InCombatLockdown() then
        if not auto and not self.whatsNewDue then self:Print("What's new opens when you leave combat.") end
        self.whatsNewDue = auto and "auto" or "replay"
        self.events:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    self.whatsNewDue = nil
    local welcome = ns.Welcome
    local shown = welcome and securecallfunction(welcome.ShowWhatsNew, welcome, auto)
    if not auto then return end
    self.db.global.whatsNewSeen = self.whatsNewRelease
    if shown then return end
    self:Print("See what's new in this version with /hst whatsnew.")
end

-- Opens the setup wizard (Settings/Welcome.lua): at once, or with a fight under way, when it ends. first: this is the
-- account's first login, which is over once the wizard has shown; should it fail to, one chat line says what's on and
-- where to choose.
function HST:ShowWelcome(first)
    first = first == true or self.welcomeDue == "first"
    if InCombatLockdown() then
        if not first and not self.welcomeDue then self:Print("The setup wizard opens when you leave combat.") end
        self.welcomeDue = first and "first" or "replay"
        self.events:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    self.welcomeDue = nil
    -- An error in the wizard is reported like any other, and doesn't leave a first login without its introduction.
    local shown = ns.Welcome and securecallfunction(ns.Welcome.Show, ns.Welcome, first)
    if not first then return end
    self.db.global.introduced = true
    if shown then return end
    local on, total = self:CountEnabled()
    self:Print(on .. " of " .. total .. " tweaks are on. Type /hst" .. (self:MinimapButtonOn() and " or click the minimap button" or "")
        .. " to choose yours.")
end

-- A copy of saved data, tables and all.
local function DeepCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = DeepCopy(v) end
    return copy
end

-- This character's key in the database: "Name - Realm", or on WoW Forever, where names are unique across the region,
-- "First Surname" (the key AceDB-3.0 r39 gives it); and its first name. Nil while the game doesn't know the name yet.
local function CharacterKey(realm)
    local name, surname = (UnitNameUnmodified or UnitName)("player")
    if not name or name == "" or name == UNKNOWN_NAME then return nil end
    if ns.RegionalNames() then return (surname and surname ~= "") and (name .. " " .. surname) or name, name end
    return name .. " - " .. realm, name
end

-- On this client UnitName("player") can return "Unknown" while addons load, and AceDB builds its
-- character key at that moment. Once the real name is known, bind per-character data (in this
-- database and its module namespaces) and the profile choice to it. Data saved under the
-- placeholder is merged; when both entries record /played, the higher one is newer.
-- Before this addon knew WoW Forever's surnames, every character there with the same first name shared one entry,
-- "First - Realm". A character with no entry of its own yet starts from a copy of it, as it was; the shared entry stays
-- for the others.
function HST:FixCharacterKey()
    local db = self.db
    local key, first = CharacterKey(db.keys.realm)
    if not key then return end
    self.charKey = key
    local regional = ns.RegionalNames()
    local shared = regional and (first .. " - " .. db.keys.realm) or nil
    -- AceDB still saves profile choices under the shared entry; it keeps the choice it had, for the others.
    self.sharedKey, self.sharedChoice = shared, shared and db.sv.profileKeys[shared]
    local databases = { db }
    for _, child in pairs(db.children or {}) do databases[#databases + 1] = child end
    for _, child in ipairs(databases) do
        local chars = child.sv.char
        if chars then
            local stale = { child.keys.char, UNKNOWN_NAME .. " - " .. child.keys.realm, regional and UNKNOWN_NAME or nil }
            for _, old in ipairs(stale) do
                local data = old ~= key and old ~= shared and chars[old]
                if data then
                    local current = chars[key]
                    if not current or (tonumber(data.played) or 0) > (tonumber(current.played) or 0) then chars[key] = data end
                    chars[old] = nil
                end
            end
            if shared and not chars[key] and chars[shared] then chars[key] = DeepCopy(chars[shared]) end
        end
        if child.keys.char ~= key then
            child.keys.char = key
            rawset(child, "char", nil) -- AceDB rebuilds it from sv.char[key] on next use
        end
    end
    -- The first time a character uses its surname key, it keeps the profile its shared entry had chosen (AceDB may
    -- already have recorded the default under the new key).
    local chosen = db.sv.profileKeys[key]
    if shared then
        local moved = db.global.surnameKeys or {}
        db.global.surnameKeys = moved
        if not moved[key] then
            moved[key] = true
            chosen = db.sv.profileKeys[shared] or chosen
        end
    end
    if chosen and chosen ~= db:GetCurrentProfile() then db:SetProfile(chosen) end
    self:SaveProfileChoice()
end

-- AceDB saves the profile choice under its own key, which may be the placeholder.
function HST:SaveProfileChoice()
    if not self.charKey then return end
    local keys = self.db.sv.profileKeys
    keys[self.charKey] = self.db.keys.profile
    keys[UNKNOWN_NAME .. " - " .. self.db.keys.realm] = nil
    if ns.RegionalNames() then keys[UNKNOWN_NAME] = nil end
    if self.sharedKey then keys[self.sharedKey] = self.sharedChoice end
end

-- Counts profile switches, copies, resets and deletes. Work begun for one profile (an open color picker, a
-- confirmation) notes the count and stops applying once it changes.
HST.profileGeneration = 0
function HST:OnProfileEvent(event)
    self.profileGeneration = self.profileGeneration + 1
    -- Before a switch or delete (OnProfileShutdown) an open color picker ends while its profile is still active.
    if ns.Widgets then ns.Widgets.EndColorEdit() end
    if event == "OnProfileShutdown" then return end
    -- Deleting the shared entry's profile takes the choice away from it too.
    if event == "OnProfileDeleted" and self.sharedKey then self.sharedChoice = self.db.sv.profileKeys[self.sharedKey] end
    if event == "OnProfileChanged" then self:SaveProfileChoice(); self:ListProfiles() end
    self:RefreshSettings()
end

-- AceDB lists the profiles saved in this database itself, but module settings are saved in namespaces, and this
-- database only saves a profile once something reads it there. Every profile in use or saved by a module is entered
-- here too, so every character can see it (AceDB keeps empty profiles of a main database).
function HST:ListProfiles()
    local profiles = self.db.profiles
    profiles[self.db:GetCurrentProfile()] = profiles[self.db:GetCurrentProfile()] or {}
    for _, namespace in pairs(self.db.sv.namespaces or {}) do
        for name in pairs(namespace.profiles or {}) do profiles[name] = profiles[name] or {} end
    end
end

-- Tweaks folded into others. ns.Retire(oldKey, spec) registers one; HST:AdoptRetired() then, once per account, carries
-- the old tweak's on/off and every profile's settings over to the tweak that took it in, so nobody loses a choice.
--   spec.into: the key of the tweak that took it in.
--   spec.defaults: the old tweak's setting defaults (AceDB saves only what differs from them).
--   spec.enabledByDefault: the old tweak's own default for being on (true unless false).
--   spec.adopt(read, write, wasOn, profileName, hostWasOn): per profile saved under either tweak. read(key) is the old
--     value or its default; write is the new tweak's saved profile table (raw: only what differs from its defaults
--     counts). The new tweak is on afterwards if either was. When the old one was on and the new one off, adopt turns
--     the new one's own parts off in write, so the player sees what they saw before. With no spec.into,
--     adopt(read, nil, wasOn) writes where the setting belongs and nothing is turned on.
-- The old namespace's data is left where it was; global.retired[oldKey] keeps this from running twice.
local retired = {}
function ns.Retire(oldKey, spec)
    spec.key = oldKey
    retired[#retired + 1] = spec
end

-- What else an account from before 7.0 keeps: a tweak that was on by default and no longer is, or a feature that moved
-- to a tweak that stays. ns.CarryOver(fn) registers fn(stored, namespaces, profiles); it runs once for such an account,
-- before the retired tweaks (one of them may turn on a tweak fn asks about).
--   stored: the on/off states the player had saved, by tweak (nil: never changed from its default then).
--   namespaces: every tweak's saved data. profiles: the names of the account's profiles, as keys.
local carried = {}
function ns.CarryOver(fn) carried[#carried + 1] = fn end

-- Every profile of the account, as keys. AceDB drops a namespace's profile with nothing saved, so one left at the
-- defaults is only known from the main database's own lists: its profiles and every character's choice. "Default" is
-- the one a new character starts on.
function HST:SavedProfiles()
    local sv = self.db.sv
    local names = { Default = true, [self.db:GetCurrentProfile()] = true }
    for name in pairs(sv.profiles or {}) do names[name] = true end
    for _, name in pairs(sv.profileKeys or {}) do names[name] = true end
    for _, namespace in pairs(sv.namespaces) do
        for name in pairs(namespace.profiles or {}) do names[name] = true end
    end
    return names
end

-- One retired tweak's settings and on/off, carried into the tweak that took it in, in each of the profiles named.
function HST:AdoptOne(spec, namespaces, names)
    local global = self.db.global
    -- Raw: global.modules answers true ("*") for any key nothing saved.
    local stored = rawget(global.modules, spec.key)
    local wasOn
    if stored == nil then wasOn = spec.enabledByDefault ~= false else wasOn = stored == true end
    if not spec.into then
        local old = namespaces[spec.key]
        local saved = old and old.profiles and old.profiles[self.db:GetCurrentProfile()] or {}
        spec.adopt(function(key)
            local value = saved[key]
            if value == nil and spec.defaults then value = spec.defaults[key] end
            return value
        end, nil, wasOn)
        global.modules[spec.key] = nil
        return
    end
    local hostStored = rawget(global.modules, spec.into)
    local hostWasOn
    if hostStored == nil then hostWasOn = self.defaults.global.modules[spec.into] ~= false else hostWasOn = hostStored == true end
    local old = namespaces[spec.key]
    local profiles = old and old.profiles or {}
    local host = namespaces[spec.into] or {}
    namespaces[spec.into] = host
    host.profiles = host.profiles or {}
    -- A profile that never touched the old tweak still takes its defaults into the new one.
    for name in pairs(names) do
        local saved = profiles[name] or {}
        local function read(key)
            local value = saved[key]
            if value == nil and spec.defaults then value = spec.defaults[key] end
            return value
        end
        host.profiles[name] = host.profiles[name] or {}
        spec.adopt(read, host.profiles[name], wasOn, name, hostWasOn)
    end
    global.modules[spec.into] = wasOn or hostWasOn
    global.modules[spec.key] = nil
end

-- A profile string's settings (modules: namespace -> settings) for retired tweaks, carried into the tweaks that took
-- them in, as AdoptRetired carries saved ones. A string has no on/off, so only the settings come along: with both
-- tweaks given as off, adopt switches nothing.
function HST:AdoptRetiredSettings(modules)
    for _, spec in ipairs(retired) do
        local saved = spec.into and modules[spec.key]
        if type(saved) == "table" then
            local host = type(modules[spec.into]) == "table" and modules[spec.into] or {}
            modules[spec.into] = host
            spec.adopt(function(key)
                local value = saved[key]
                if value == nil and spec.defaults then value = spec.defaults[key] end
                return value
            end, host, false, nil, false)
            modules[spec.key] = nil
        end
    end
end

-- The on/off states an account had saved before this login, by tweak, or nil for a new account. Any saved data makes it
-- an old one: AceDB saves only what differs from the defaults, so a tweak the player had but never changed left no trace
-- of its own. Read before AceDB opens the data, as it fills in the defaults.
local function StoredStates()
    local sv = _G.HastesSuperTweaksDB
    if type(sv) ~= "table" or next(sv) == nil then return nil end
    local states = {}
    for key, on in pairs(sv.global and sv.global.modules or states) do states[key] = on end
    return states
end

-- stored: see StoredStates. A new account has nothing to carry over: every tweak starts at its default.
function HST:AdoptRetired(stored)
    local sv, global = self.db.sv, self.db.global
    sv.namespaces = sv.namespaces or {}
    local namespaces = sv.namespaces
    local names = stored and self:SavedProfiles()
    if not global.retired then
        global.retired = {}
        if stored then
            -- Accounts from before the welcome message have no mark that they've had one.
            global.introduced = true
            for _, fn in ipairs(carried) do fn(stored, namespaces, names) end
        end
    end
    for _, spec in ipairs(retired) do
        if not global.retired[spec.key] then
            global.retired[spec.key] = true
            if stored then self:AdoptOne(spec, namespaces, names) end
        end
    end
end

function HST:OnInitialize()
    local stored = StoredStates()
    self.db = LibStub("AceDB-3.0"):New("HastesSuperTweaksDB", self.defaults, true)
    self:AdoptRetired(stored)
    for _, event in ipairs({ "OnProfileShutdown", "OnProfileChanged", "OnProfileCopied", "OnProfileReset", "OnProfileDeleted" }) do
        self.db.RegisterCallback(self, event, "OnProfileEvent")
    end
    self:ListProfiles()
    ns.Widgets.SetTheme(self.db.global.theme)
    self:ApplyAccent()
    ns.Widgets.SetSounds(self.db.global.sounds ~= false)
    ns.Widgets.SetAnimate(self.db.global.animate ~= false)
    ns.SetMoneyLetters(self.db.global.moneyLetters == true)
    self:SetBarTexture(self.db.global.barTexture, false)
    for _, module in ipairs(self:Features()) do
        module:SetEnabledState(self.db.global.modules[module:GetName()] and not module.info.unavailable)
    end
    self:RegisterChatCommand("hst", "Command")
    self:RegisterChatCommand("hxp", "LegacyCommand")
end

-- Characters in a UTF-8 string, as the game counts them.
local function Utf8Length(text)
    if strlenutf8 then return strlenutf8(text) end
    return (select(2, text:gsub("[^\128-\191]", "")))
end

-- AceDB takes profile names of 1 to 50 characters (newer copies loaded by other addons raise an error otherwise).
HST.PROFILE_NAME_MAX = 50
-- Text without the spaces around it. What a profile holds can be any text (an imported one), and "^%s*(.-)%s*$"
-- takes minutes on text with a long run of spaces inside it.
local function Trim(text)
    return text:find("%S") and text:match("^%s*(.*%S)") or ""
end
ns.Trim = Trim
function HST:ValidProfileName(name)
    name = type(name) == "string" and Trim(name) or ""
    if name == "" then return false, "Enter a profile name." end
    if Utf8Length(name) > self.PROFILE_NAME_MAX then
        return false, "Profile names can be at most " .. self.PROFILE_NAME_MAX .. " characters long."
    end
    return true, name
end

-- The Profiles and About pages, built the first time the settings window shows them (see ns.LazyOptions).
-- Profiles cover every module's settings; module on/off states and statistics are separate. The Export and Import
-- cards are ProfileStrings.lua's.
function HST:ProfileOptions()
    if self.profileOptions then return self.profileOptions end
    local db = self.db
    local share = self:ProfileShareOptions()
    local function values(list)
        local result = {}; for _, item in ipairs(list) do result[item] = item end; return result
    end
    local function others()
        local result = values(db:GetProfiles())
        result[db:GetCurrentProfile()] = nil
        return result
    end
    local function none() return next(others()) == nil end
    -- Another saved profile: never the active one (a switch may have come between choosing and confirming).
    local function other(name) return name ~= db:GetCurrentProfile() and rawget(db.profiles, name) ~= nil end
    self.profileOptions = { type = "group", name = "Profiles", args = {
        help = { type = "description", order = 0, fontSize = "medium",
            name = "Profiles hold every tweak's settings. Which tweaks are on is shared by all characters, and statistics are saved per character." },
        profile = { type = "group", inline = true, name = "Profile", order = 1, args = {
            current = { type = "select", name = "Active profile", order = 1,
                values = function() return values(db:GetProfiles()) end,
                get = function() return db:GetCurrentProfile() end, set = function(_, name) db:SetProfile(name) end },
            new = { type = "input", name = "New profile", order = 2, get = function() return "" end,
                desc = "Creates a profile with default settings, or switches to it if the name exists. Press Enter to apply.",
                validate = function(_, name)
                    local ok, problem = self:ValidProfileName(name)
                    return ok or problem
                end,
                set = function(_, name)
                    local ok, trimmed = self:ValidProfileName(name)
                    if ok then db:SetProfile(trimmed) end
                end },
        } },
        manage = { type = "group", inline = true, name = "Manage", order = 2, args = {
            copy = { type = "select", name = "Copy from", order = 1,
                confirm = function(_, name) return "Replace the active profile's settings with \"" .. name .. "\"?" end,
                values = others, disabled = none,
                get = function() return nil end, set = function(_, name) if other(name) then db:CopyProfile(name) end end },
            delete = { type = "select", name = "Delete profile", order = 2,
                confirm = function(_, name) return "Delete profile \"" .. name .. "\"?" end,
                values = others, disabled = none,
                get = function() return nil end, set = function(_, name) if other(name) then db:DeleteProfile(name) end end },
            reset = { type = "execute", name = "Reset profile", order = 3, confirm = true,
                confirmText = "Restore the active profile to default settings?", func = function() db:ResetProfile() end },
        } },
        export = share.export,
        import = share.import,
    } }
    return self.profileOptions
end

-- The About page: the addon at a glance (drawn by the settings window: "aboutHero", "aboutPerformance"), the newest
-- release's headlines, every slash command grouped by its tweak's category, and the credits.
function HST:AboutOptions()
    if self.aboutOptions then return self.aboutOptions end
    local args = {
        hero = { type = "aboutHero", order = 1,
            name = "Opinionated and highly optimized quality-of-life tweaks for WoW Forever in one neat package." },
        performance = { type = "aboutPerformance", order = 3 },
        credits = { type = "group", inline = true, name = "Credits", order = 100, args = {
            text = { type = "description", order = 1, fontSize = "medium",
                name = "XP Tracker is inspired by Luxthos and Daemoos's XP WeakAura." },
            contributors = { type = "description", order = 2, fontSize = "medium",
                name = "Contributors: DenialAdams." },
        } },
    }
    args.news = self:WhatsNewOptions()
    for i, group in ipairs(self:CommandGroups()) do
        group.order = 10 + i
        args["commands" .. i] = group
    end
    self.aboutOptions = { type = "group", name = "About", args = args }
    return self.aboutOptions
end

-- The About page's "What's new": the newest release's headlines (highlights, then new features, then changes; four at
-- most, an even count filling the two columns) and a link to all its notes. Read from the patch notes page's own
-- releases (HST:PatchNoteReleases), so patch releases are folded in as they are there.
local NEWS_MOST = 4
function HST:WhatsNewOptions()
    local release = self:PatchNoteReleases()[1]
    if not release then return nil end
    local args, n = {}, 0
    if release.summary then
        args.summary = { type = "description", order = 0, fontSize = "medium", name = release.summary }
    end
    local function add(list, highlight)
        for _, note in ipairs(list or {}) do
            if n == NEWS_MOST then return end
            n = n + 1
            args["note" .. n] = { type = "headline", order = n, note = note, highlight = highlight }
        end
    end
    add(release.highlights, true)
    add(release.new)
    add(release.changed)
    add(release.fixed)
    local counts = {}
    for _, kind in ipairs(self.patchNoteKinds) do
        local list = release[kind.key]
        if list and #list > 0 then counts[#counts + 1] = #list .. " " .. kind.name:lower() end
    end
    args.all = { type = "link", order = NEWS_MOST + 1, width = "full", name = "All patch notes",
        desc = "Version " .. release.version .. (#counts > 0 and (": " .. table.concat(counts, ", ")) or "") .. ".",
        func = function() self.settingsPanel:ShowNotes() end }
    return { type = "group", inline = true, name = "What's new in " .. release.version, order = 2, args = args }
end

-- Graphite's accent: the player's class color, unless that's turned off.
function HST:ApplyAccent()
    local color
    if self.db.global.classAccent ~= false then
        local class = select(2, UnitClass("player"))
        local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
        if c then color = { c.r, c.g, c.b } end
    end
    ns.Widgets.SetAccent(color)
end

-- The New Patch Dot's description, on the patch notes page and in the settings window's own settings.
HST.NOTES_DOT_TIP = "Blinks a dot on the version beside the title while there are patch notes you haven't opened."

-- The settings window's own settings, behind the cog in its title bar; saved account-wide. "theme" is drawn by the
-- settings window only (Settings/Panel.lua).
function HST:GeneralOptions()
    if self.generalOptions then return self.generalOptions end
    self.generalOptions = { type = "group", name = "Settings", args = {
        appearance = { type = "group", inline = true, name = "Appearance", order = 1, args = {
            theme = { type = "theme", order = 1, name = "Theme",
                get = function() return ns.Widgets.theme.key end,
                set = function(_, key)
                    self.db.global.theme = key ~= ns.Widgets.DEFAULT_THEME and key or nil
                    ns.Widgets.SetTheme(key)
                end },
            classAccent = { type = "toggle", order = 2, name = "Class Color Accent",
                desc = "Uses your class color as the accent color in every window this addon has.",
                hidden = function() return not ns.Widgets.theme.accentable end,
                get = function() return self.db.global.classAccent ~= false end,
                set = function(_, on)
                    -- Saved only when off.
                    if on then self.db.global.classAccent = nil else self.db.global.classAccent = false end
                    self:ApplyAccent()
                end },
            animate = { type = "toggle", order = 3, name = "Animate previews",
                get = function() return self.db.global.animate ~= false end,
                set = function(_, on)
                    -- Saved only when off.
                    if on then self.db.global.animate = nil else self.db.global.animate = false end
                    ns.Widgets.SetAnimate(on)
                end },
            moneyLetters = { type = "toggle", order = 4, name = "Letter Money Format",
                desc = "Shows money as letters (1g 1s 1c) instead of coin icons.",
                get = function() return self.db.global.moneyLetters == true end,
                set = function(_, on)
                    -- Saved only when on.
                    self.db.global.moneyLetters = on or nil
                    ns.SetMoneyLetters(on)
                end },
            barTexture = { type = "select", order = 5, name = "Bar texture", mediaKind = "statusbar",
                desc = "Used by every tweak whose texture is set to Global.",
                values = function() return (ns.MediaChoices("statusbar")) end,
                sorting = function() return select(2, ns.MediaChoices("statusbar")) end,
                get = function() return ns.BarTexture(ns.GLOBAL_TEXTURE) end,
                set = function(_, name) self:SetBarTexture(name) end },
            everyTweak = { type = "execute", order = 6, name = "Use on every tweak",
                desc = "Sets every tweak's bar texture to Global.",
                confirm = true,
                confirmText = "Set every tweak's bar texture to Global? Textures chosen on tweak pages are replaced.",
                func = function() self:UseGlobalTextureEverywhere() end },
        } },
        window = { type = "group", inline = true, name = "Window", order = 2, args = {
            sounds = { type = "toggle", order = 1, name = "Click Sounds",
                get = function() return self.db.global.sounds ~= false end,
                set = function(_, on)
                    -- Saved only when off.
                    if on then self.db.global.sounds = nil else self.db.global.sounds = false end
                    ns.Widgets.SetSounds(on)
                end },
            notesDot = { type = "toggle", order = 2, name = "New Patch Dot", desc = HST.NOTES_DOT_TIP,
                get = function() return self:NotesDotOn() end,
                set = function(_, on) self:SetNotesDot(on); self:PaintSettingsPip() end },
            minimapButton = { type = "toggle", order = 2.5, name = "Minimap Button",
                desc = "A button on the edge of your minimap that opens these settings. Drag it to move it.",
                get = function() return self:MinimapButtonOn() end,
                set = function(_, on) self:SetMinimapButton(on) end },
            cpuGraph = { type = "toggle", order = 3, name = "CPU graph",
                hidden = function() return not self:CanShowCpuGraph() end,
                get = function() return self.db.global.cpuGraph == true end,
                set = function(_, on)
                    self.db.global.cpuGraph = on or nil -- saved only when on
                    self:ApplyCpuGraph()
                end },
            reset = { type = "execute", order = 4, name = "Reset window",
                desc = "Back to the middle of the screen, at the default size and scale.",
                func = function() self:ResetSettingsWindow() end },
        } },
        chat = { type = "group", inline = true, name = "Chat", order = 3, args = {
            -- The chat windows open now, in their order; saved only when not the first.
            chatFrame = { type = "select", order = 1, name = "Chat Window",
                desc = "Which chat window receives addon messages.",
                values = function()
                    local names = {}
                    for i = 1, NUM_CHAT_WINDOWS or 10 do
                        local _, name = ChatWindow(i)
                        if name then names[i] = name end
                    end
                    return names
                end,
                sorting = function()
                    local order = {}
                    for i = 1, NUM_CHAT_WINDOWS or 10 do
                        if ChatWindow(i) then order[#order + 1] = i end
                    end
                    return order
                end,
                get = function()
                    local index = self.db.global.chatFrame
                    return ChatWindow(index) and index or 1
                end,
                set = function(_, index) self.db.global.chatFrame = index ~= 1 and index or nil end },
        } },
        start = { type = "group", inline = true, name = "Starting points", order = 4, args = {} },
    } }
    -- The setup wizard, which offers these and more, comes first.
    self.generalOptions.args.start.args.wizard = { type = "execute", order = 0, name = "Setup Wizard",
        desc = "Replay the interactive first-time setup walkthrough (/hst welcome).",
        func = function() self:ShowWelcome() end }
    self.generalOptions.args.start.args.whatsnew = { type = "execute", order = 0.5, name = "What's New",
        desc = "Replay the tour of what's new in this version (/hst whatsnew).",
        func = function() self:ShowWhatsNew() end }
    -- The starting points.
    for i, point in ipairs(self.startingPoints) do
        self.generalOptions.args.start.args["point" .. i] = { type = "execute", order = i, name = point.name,
            desc = function() return self:StartingPointTip(point) end,
            confirm = point.confirm ~= nil, confirmText = point.confirm,
            func = function() self:ApplyStartingPoint(point) end }
    end
    return self.generalOptions
end

function HST:OnEnable()
    -- Runs before the modules' OnEnable, so they read per-character data under the right key.
    -- An error still shows, and doesn't leave the profile handlers skipped.
    self.loginSwitch = true
    local ok, err = pcall(self.FixCharacterKey, self)
    self.loginSwitch = nil
    if not ok then error(err, 0) end
    -- The class may not be known yet while addons load.
    self:ApplyAccent()
    ns.RegisterMedia()
    self:ApplyMinimapButton()
    self.events = CreateFrame("Frame")
    self.events:RegisterEvent("PLAYER_ENTERING_WORLD")
    self.events:SetScript("OnEvent", function(_, event, initial, reload)
        -- The fight that kept the setup wizard waiting is over (HST:ShowWelcome).
        if event == "PLAYER_REGEN_ENABLED" then
            self.events:UnregisterEvent("PLAYER_REGEN_ENABLED")
            if self.welcomeDue then return self:ShowWelcome() end
            if self.whatsNewDue then return self:ShowWhatsNew() end
            return
        end
        self.events:UnregisterEvent("PLAYER_ENTERING_WORLD")
        self:EnsureCharacterKey()
        -- How this session entered the world, for modules turned on later (they missed the event).
        self.worldEntry = { initial = initial and true or false, reload = reload and true or false }
        self:Introduce()
    end)
end

-- Modules call this before touching per-character data after login.
function HST:EnsureCharacterKey()
    if not self.charKey then self:FixCharacterKey() end
end

-- Slash commands: /hst opens or closes settings, and /hst <module> opens that module's settings. Modules can add
-- words of their own (HST.commands[word] = function(rest)), which get the rest of the line as typed, item links and
-- all. /hxp holds the XP bar's words (HST.xpCommands); on its own it opens the XP Tracker
-- settings.
HST.commands, HST.xpCommands = {}, {}
-- /hst welcome replays the setup wizard, and /hst whatsnew the tour of what's new in this release.
HST.commands.welcome = function() HST:ShowWelcome() end
HST.commands.whatsnew = function() HST:ShowWhatsNew() end
local function Split(message)
    return (message or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
end

function HST:Command(message)
    local word = Split(message)
    if word == "" then return self:ToggleSettings() end
    local handler = self.commands[word]
    if handler then return handler((message or ""):match("^%s*%S+%s*(.-)%s*$")) end
    for _, module in ipairs(self:Features()) do
        if word == module:GetName():lower() or word == (module.info.command or "") then
            return self:OpenSettings(module:GetName())
        end
    end
    if word ~= "help" then self:Print("Unknown command: " .. word) end
    local words = {}
    for _, module in ipairs(self:Features()) do
        if module.info.command then words[#words + 1] = module.info.command end
    end
    table.sort(words)
    self:Print("/hst opens settings; /hst <tweak> opens a tweak's settings (" .. table.concat(words, ", ")
        .. "). Also: /hst welcome (replays the setup wizard), /hst whatsnew (replays what's new in this version), /hst clutter list, /hst keep <item>, /hst sell <item>, /hst mail check, /hst sort, /hst refresh now, /hft (shows or hides Farm Tracker), /hea (shows or hides Enemy Alerter). XP bar commands: /hxp help.")
end

-- What the About page says about the /hst words (HST.commands). The commands listed are the ones registered, in
-- HST.commands, each tweak's info.command, HST.xpCommands and SLASH_COMMANDS below; this only describes them.
-- [word] = { the tweak it belongs to (nil: the addon's own), what it does, args = what follows it,
-- more = { { words after it, what they do }, ... } }. A word that's also a tweak's info.command needn't name the tweak.
local COMMAND_HELP = {
    welcome = { nil, "Replay the setup wizard" },
    whatsnew = { nil, "Replay what's new in this version" },
    alts = { "AltDashboard", "Show or hide the dashboard" },
    upgrades = { "SuperAuctionHouse", "Open the Upgrades tab",
        more = { { "scan", "Scan the auction house for upgrades" }, { "max <gold>", "Set the max per item" },
            { "budget <gold>", "Set the total budget" } } },
    cleaner = { "BagCleaner", "Open its settings", more = { { "list", "Your stacks, and which it can offer" } } },
    sort = { "BagTweaks", "Clean up your bags" },
    bars = { "BarSnapshot", "Show or hide your snapshots",
        more = { { "save <name>", "Save your action bars" }, { "restore <name>", "Put saved action bars back" } } },
    camp = { "CampfireHelper", "Open its settings", more = { { "check", "Every camp timer, in chat" } } },
    death = { "DeathRecap", "Show or hide your last death", more = { { "test", "Show the death panel" },
        { "res", "Show it with a resurrection offered" } } },
    rolls = { "LootWindow", "Open its settings" },
    enemies = { "EnemyAlerter", "Open its settings", more = { { "list", "Enemies seen lately, in chat" },
        { "kos <name>", "Kill on sight (again to undo)" }, { "ignore <name>", "Ignore a player (again to undo)" } } },
    farm = { "FarmTracker", "Open its settings" },
    flight = { "FlightTimer", "Test the landing alert", more = { { "stop", "Stop the flight timer" } } },
    upgrade = { "GearUpgrades", "An item's stats and upgrade scores", args = "<item>" },
    instances = { "InstanceTracker", "Show or hide the tracker" },
    mail = { "MailHelper", "Open its settings", more = { { "check", "Mail expiring soon, in chat" } } },
    mailguard = { "MailHelper", "Open its settings" },
    ready = { "ReadyCheck", "Open its settings", more = { { "check", "Check your group's buffs" } } },
    keep = { "SellClutter", "Never sell an item (again to undo)", args = "<item>" },
    sell = { "SellClutter", "Always sell an item (again to undo)", args = "<item>" },
    clutter = { "SellClutter", "Open its settings", more = { { "list", "What it would sell now" } } },
    ahpost = { "SuperAuctionHouse", "Scan your bags to post" },
    ahcancel = { "SuperAuctionHouse", "Scan your auctions to cancel" },
    ahscan = { "SuperAuctionHouse", "Scan the auction house's prices" },
    ahprices = { "SuperAuctionHouse", "This realm's saved prices, in chat" },
    refresh = { "WorldRefresh", "Open its settings", more = { { "now", "Refresh the world now" } } },
}
-- Slash commands of their own, by their SlashCmdList key: listed while registered.
local SLASH_COMMANDS = {
    { key = "HSTSUPERAH", module = "SuperAuctionHouse", text = "Open it, live or with saved data" },
    { key = "HSTINSTANCES", module = "InstanceTracker", text = "Show or hide the tracker" },
    { key = "HSTFARM", module = "FarmTracker", text = "Show or hide the panel" },
    { key = "HSTENEMIES", module = "EnemyAlerter", text = "Show or hide the panel" },
}
local XP_HELP = {
    show = "Turn the bar on", hide = "Turn the bar off", lock = "Lock the bar in place",
    unlock = "Unlock the bar to drag it", center = "Move the bar to the middle", preview = "Show the bar with sample data",
    resetstats = "Restart the XP/hour session",
}

-- The About page's command sections: the addon's own commands, then each category's, in the sidebar's order and each
-- tweak's commands in its order there. A row ("command", drawn by the settings window) is a command (name), what it
-- does (desc), its tweak (module) and, for one that needs nothing typed after it, run. Built once, with the page.
function HST:CommandGroups()
    local owned, general = {}, {}
    local function row(rows, line, text, module, run)
        -- A command with words still to fill in can only be typed.
        if line:find("<", 1, true) then run = nil end
        rows[#rows + 1] = { type = "command", order = #rows + 1, name = line, desc = text, module = module, run = run }
    end
    local function hst(line) return function() self:Command(line) end end
    -- Which tweak each /hst word belongs to.
    local byCommand = {}
    for _, module in ipairs(self:Features()) do
        if module.info.command then byCommand[module.info.command] = module:GetName() end
    end
    local words = {}
    for word in pairs(self.commands) do words[#words + 1] = word end
    table.sort(words)
    for _, word in ipairs(words) do
        local help = COMMAND_HELP[word] or {}
        local key = help[1] or byCommand[word]
        if key and self:GetModule(key, true) then
            owned[key] = owned[key] or {}
            table.insert(owned[key], word)
        else
            general[#general + 1] = word
        end
    end
    local rows = {}
    row(rows, "/hst", "Open or close this window")
    row(rows, "/hst help", "Every command, in chat", nil, hst("help"))
    for _, word in ipairs(general) do
        local help = COMMAND_HELP[word] or {}
        row(rows, "/hst " .. word, help[2] or "", nil, hst(word))
    end
    local groups = { { type = "group", inline = true, name = "Commands: General", args = rows } }
    local function addWord(list, key, word)
        local help = COMMAND_HELP[word] or {}
        local line = "/hst " .. word
        row(list, help.args and (line .. " " .. help.args) or line, help[2] or "Open its settings", key, hst(word))
        for _, more in ipairs(help.more or {}) do
            row(list, line .. " " .. more[1], more[2], key, hst(word .. " " .. more[1]))
        end
    end
    local byCategory = {}
    for _, module in ipairs(self:Features()) do
        local key, info = module:GetName(), module.info
        local list = byCategory[info.category]
        if not list then
            list = {}
            byCategory[info.category] = list
        end
        -- Its own word first (the one that opens its settings when nothing else takes it), then any others.
        local mine = owned[key] or {}
        if info.command then
            if not self.commands[info.command] then
                row(list, "/hst " .. info.command, "Open its settings", key, hst(info.command))
            end
            for i, word in ipairs(mine) do
                if word == info.command then
                    table.remove(mine, i)
                    table.insert(mine, 1, word)
                    break
                end
            end
        end
        for _, word in ipairs(mine) do addWord(list, key, word) end
        for _, slash in ipairs(SLASH_COMMANDS) do
            local line, handler = _G["SLASH_" .. slash.key .. "1"], SlashCmdList and SlashCmdList[slash.key]
            if slash.module == key and line and handler then
                row(list, line, slash.text, key, function() handler("") end)
            end
        end
        if key == "XPTracker" then
            row(list, "/hxp", "Open its settings", key, function() self:LegacyCommand("") end)
            for _, word in ipairs(self:CommandList()) do
                row(list, "/hxp " .. word, XP_HELP[word] or "", key, function() self:LegacyCommand(word) end)
            end
        end
    end
    for _, category in ipairs(self.categories) do
        local list = byCategory[category.key]
        if list and #list > 0 then
            groups[#groups + 1] = { type = "group", inline = true, name = "Commands: " .. category.name, args = list }
        end
    end
    -- args are keyed by name, as option tables are.
    for _, group in ipairs(groups) do
        local list = group.args
        group.args = {}
        for i, option in ipairs(list) do group.args[("c%03d"):format(i)] = option end
    end
    return groups
end

function HST:LegacyCommand(message)
    local word, rest = Split(message)
    if word == "" then return self:OpenSettings("XPTracker") end
    local handler = self.xpCommands[word]
    if handler then return handler(rest) end
    if word ~= "help" then self:Print("Unknown command: /hxp " .. word) end
    self:Print("/hxp opens XP Tracker settings. Also: " .. table.concat(self:CommandList(), ", ") .. ".")
end

function HST:CommandList()
    local words = {}
    for word in pairs(self.xpCommands) do words[#words + 1] = word end
    table.sort(words)
    return words
end

-- Links shown as icons at the bottom of the settings sidebar; empty ones show as "coming soon".
HST.links = {
    { key = "github", name = "GitHub", icon = "Interface\\AddOns\\HastesSuperTweaks\\Art\\GitHub", url = "https://github.com/hastecraft/super-tweaks" },
    { key = "discord", name = "Discord", icon = "Interface\\AddOns\\HastesSuperTweaks\\Art\\Discord", url = "https://discord.gg/9kBR4Tnkxc" },
    { key = "donate", name = "Donate", icon = "Interface\\AddOns\\HastesSuperTweaks\\Art\\Heart", url = "" },
}

---------------------------------------------------------------------------
-- Shared helpers for modules
---------------------------------------------------------------------------
-- Values this client may hide from addons (secret values) can be displayed but not compared, used as
-- table keys or tested; check anything read from the game before doing that.
ns.IsSecret = issecretvalue or function() return false end
local IsSecret = ns.IsSecret

-- Secret-safe reads of a number or non-empty string from a game API.
function ns.Number(value)
    if IsSecret(value) or type(value) ~= "number" then return nil end
    return value
end

function ns.Text(value)
    if IsSecret(value) or type(value) ~= "string" or value == "" then return nil end
    return value
end

-- ns.SpellName(id): a spell's name by its ID; nil when the game hides it or has none.
function ns.SpellName(id)
    local name = C_Spell.GetSpellName(id)
    if IsSecret(name) or type(name) ~= "string" then return nil end
    return name
end

-- ns.SpellUsable(id): whether a spell can be cast now, its cost aside (an alert's ability is still lit up); nil when
-- the game won't say.
function ns.SpellUsable(id)
    local ok, usable, noPower = pcall(C_Spell.IsSpellUsable, id)
    if not ok or IsSecret(usable) or IsSecret(noPower) then return nil end
    return usable == true or noPower == true
end

-- ns.SpellCooldown(id) -> start, duration, hidden: a spell's cooldown as the game gives it; start and duration are nil
-- when it has none to give, or hides them (hidden is true then).
function ns.SpellCooldown(id)
    local ok, info = pcall(C_Spell.GetSpellCooldown, id)
    if not ok then return nil, nil, false end
    if IsSecret(info) then return nil, nil, true end
    if type(info) ~= "table" then return nil, nil, false end
    local start, duration = info.startTime, info.duration
    if IsSecret(start) or IsSecret(duration) then return nil, nil, true end
    return start, duration, false
end

-- ns.ClassColor(classFile) -> r, g, b: a class's color by its file name ("WARRIOR"); light grey for none or a hidden one.
function ns.ClassColor(classFile)
    local color = not IsSecret(classFile) and classFile and RAID_CLASS_COLORS[classFile]
    if color then return color.r, color.g, color.b end
    return 0.85, 0.85, 0.85
end

-- ns.ClassCode(classFile): a class's "|cffrrggbb" color code, kept per class; white for none or a hidden one.
local classCodes = {}
function ns.ClassCode(classFile)
    if IsSecret(classFile) or not classFile then return "|cffffffff" end
    local code = classCodes[classFile]
    if not code then
        local color = RAID_CLASS_COLORS[classFile]
        code = color and ("|cff%02x%02x%02x"):format(color.r * 255, color.g * 255, color.b * 255) or "|cffffffff"
        classCodes[classFile] = code
    end
    return code
end

-- ns.QualityColor(quality): the game's color table for an item quality ({ r, g, b, hex }), or nil for none or a hidden
-- one.
function ns.QualityColor(quality)
    if IsSecret(quality) or not quality then return nil end
    return ITEM_QUALITY_COLORS[quality]
end

-- A standalone window's own scale, or nil while it follows the settings window's. Called wherever such a window reads
-- its scale, so a scale saved before the windows followed the settings window is kept from the first time one opens.
-- Then a window's own scale was simply `scale`: one that isn't the default is a scale the player chose, and stays
-- theirs. `scaleKnown` marks a profile already looked at, so putting a window back on Auto sticks; each window's
-- defaults hold it (as false), so a profile string carries it too and an imported Auto window stays on Auto.
function ns.OwnWindowScale(profile)
    if not profile then return nil end
    if not profile.scaleKnown then
        profile.scaleKnown = true
        if not profile.scaleOverride and profile.scale and profile.scale ~= 1 then profile.scaleOverride = true end
    end
    return profile.scaleOverride and profile.scale or nil
end

-- Free slots across regular bags (excluding quivers, ammo pouches, soul/profession/reagent bags).
function ns.FreeRegularBagSlots()
    local free = 0
    for bag = 0, NUM_BAG_SLOTS or 4 do
        local count, family = C_Container.GetContainerNumFreeSlots(bag)
        if (family or 0) == 0 then free = free + (count or 0) end
    end
    return free
end

-- Builds a cached sound dropdown list (values, order) from optional leading entries, SOUNDKIT pairs ({ key, label }),
-- AuraSounds' built-in sounds, LibSharedMedia sounds, and optional trailing entries. Rebuilds only when LSM grows.
function ns.SoundMenu(cache, opts)
    local names = HST.LSM:List("sound") or {}
    if cache.count == #names then return cache.values, cache.order end
    local values, order = {}, {}
    local function add(key, label)
        if key == "None" or values[key] then return end
        values[key] = label or key
        order[#order + 1] = key
    end
    if opts and opts.first then
        for _, entry in ipairs(opts.first) do add(entry[1], entry[2]) end
    end
    if opts and opts.gameSounds and SOUNDKIT then
        for _, sound in ipairs(opts.gameSounds) do
            if SOUNDKIT[sound[1]] then add(sound[1], sound[2]) end
        end
    end
    if opts and opts.auraSounds then
        for _, choice in ipairs(ns.AuraSounds.SOUNDS) do add(choice[1], choice[1]) end
    end
    for _, name in ipairs(names) do
        if name ~= "" then add(name, name) end
    end
    if opts and opts.last then
        for _, entry in ipairs(opts.last) do add(entry[1], entry[2]) end
    end
    cache.count, cache.values, cache.order = #names, values, order
    return values, order
end

-- ns.SoundFile(key) -> sound, isKit: what a sound setting's choice plays. An Aura Sounds built-in name gives its file
-- ID, a SOUNDKIT name its kit ID (isKit true), and anything else the LibSharedMedia file of that name; nil for none
-- ("" or LibSharedMedia's None) or a sound that's gone (from an addon no longer loaded).
local builtInSounds
function ns.SoundFile(key)
    if not key or key == "" then return nil end
    if not builtInSounds then
        builtInSounds = {}
        for _, choice in ipairs(ns.AuraSounds.SOUNDS) do builtInSounds[choice[1]] = choice[2] end
    end
    local file = builtInSounds[key]
    if file then return file, false end
    local kit = SOUNDKIT[key]
    if kit then return kit, true end
    file = HST.LSM:Fetch("sound", key, true)
    if file == nil or file == 1 then return nil end
    return file, false
end

-- ns.PlaySoundChoice(key, channel) -> willPlay, handle: plays a sound setting's choice (ns.SoundFile) on channel
-- ("Master" unless given); the handle stops it (StopSound). Nothing plays for none.
function ns.PlaySoundChoice(key, channel)
    local sound, kit = ns.SoundFile(key)
    if not sound then return false end
    if kit then return PlaySound(sound, channel or "Master", true) end
    return PlaySoundFile(sound, channel or "Master")
end

-- ns.RaidWarningSound(): plays the raid warning sound on the Master channel.
function ns.RaidWarningSound()
    PlaySound(SOUNDKIT.RAID_WARNING, "Master")
end

-- Character names. On WoW Forever every character has a first name and a surname, unique across the region: the
-- game gives the surname where other clients give a realm (UnitName's second return), shows "First Surname" and also
-- takes "First-Surname". On other clients "Name-Realm" names a character on another realm.
local regionalNames
function ns.RegionalNames()
    if regionalNames == nil then regionalNames = RegionalUniqueNamesEnabled ~= nil and RegionalUniqueNamesEnabled() == true end
    return regionalNames
end

-- This character's realm, the one way the game spells it for addons, or nil while it still can't say. On WoW Forever
-- characters share regional ruleset realms ("PvP", "Normal", "Roleplay", "Roleplay PvP", "Hardcore") while
-- GetNormalizedRealmName() can be empty or vary by shard, so the active ruleset is the stable realm key.
-- The ruleset, once known: a character can't change it without logging out, so it's worked out once a session.
local ruleset

-- This character's ruleset from the game rules (Enum.GameRule.HardcoreRuleset, RPRuleset and PvPRuleset, as WoW
-- Forever 1.60.1 names them in game), or nil on a client without them: ns.RealmName then falls back to the realm's
-- name, which callers don't take for a ruleset.
local function RulesetRealm()
    if ruleset then return ruleset end
    local rules, enum = C_GameRules, Enum and Enum.GameRule
    if not (rules and rules.IsGameRuleActive and enum and enum.RPRuleset and enum.PvPRuleset) then return nil end
    local found
    if (rules.IsHardcoreActive and rules.IsHardcoreActive() == true)
        or (enum.HardcoreRuleset and rules.IsGameRuleActive(enum.HardcoreRuleset) == true) then
        found = "Hardcore"
    else
        local rp = rules.IsGameRuleActive(enum.RPRuleset) == true
        local pvp = rules.IsGameRuleActive(enum.PvPRuleset) == true
        found = rp and pvp and "Roleplay PvP" or rp and "Roleplay" or pvp and "PvP" or "Normal"
    end
    -- Kept only once logged in: before that the game may not have its rules yet, and would read as Normal.
    if IsLoggedIn() then ruleset = found end
    return found
end

function ns.RealmName()
    if ns.RegionalNames() then
        local ruleset = RulesetRealm()
        if ruleset then return ruleset end
    end
    local name = GetNormalizedRealmName()
    if IsSecret(name) or type(name) ~= "string" or name == "" then return nil end
    return name
end

-- "First Surname" on WoW Forever, from a first name and a surname (UnitName's two returns); elsewhere the name. A first
-- name that already holds the surname is left as it is. Check both for secret values first.
function ns.FullName(name, surname)
    if surname and surname ~= "" and ns.RegionalNames() and not name:find("[%s%-]") then
        local consts = Constants and Constants.CharacterNameSeparatorConsts
        return name .. (consts and consts.CHARACTERNAME_SURNAME_SEPARATOR or " ") .. surname
    end
    return name
end

-- Your name as the mail and whisper boxes take it ("First Surname" on WoW Forever), or nil while the game doesn't know
-- it yet. It doesn't change during a session, so it's read once.
local playerName
function ns.PlayerName()
    if playerName then return playerName end
    local name, surname = (UnitNameUnmodified or UnitName)("player")
    if not name or name == "" or name == UNKNOWN_NAME then return nil end
    playerName = ns.FullName(name, surname)
    return playerName
end

-- A WoW Forever name spelled one way for comparing: "First Surname", "First-Surname" and any case are the same name.
-- Check it for a secret value first.
function ns.NameKey(name)
    return (name:gsub("[%s%-]+", " "):lower())
end

-- The unit tokens C_NamePlate.GetNamePlateForUnit accepts, and false for the rest: the game raises a Lua error for
-- party<n>/raid<n> and for any compound token (party1target, boss1targetpet), so a unit followed through a group or a
-- target-of chain has to be asked about here first. Each token is worked out once; the answer is the token itself, so
-- it reads as `local plate = ns.PlateUnit(unit) and C_NamePlate.GetNamePlateForUnit(ns.PlateUnit(unit))`.
local PLATE_TOKENS = { player = true, pet = true, target = true, focus = true, mouseover = true, npc = true,
    softenemy = true, softfriend = true, softinteract = true }
local plateUnits = {}
function ns.PlateUnit(unit)
    if type(unit) ~= "string" then return false end
    local token = plateUnits[unit]
    if token == nil then
        token = (PLATE_TOKENS[unit] or unit:find("^nameplate%d+$") or unit:find("^arena%d+$")
            or unit:find("^boss%d+$")) and unit or false
        plateUnits[unit] = token
    end
    return token
end

-- The left-hand lines of a tooltip the game fills in: from its tooltip data (getData(...), where the client has it),
-- or else from a hidden tooltip (setter is its method that shows the same thing).
local scanner
local function Append(lines, text)
    if not IsSecret(text) and type(text) == "string" then lines[#lines + 1] = text end
end
local function TooltipLines(getData, setter, ...)
    local lines = {}
    if getData then
        local data = getData(...)
        local list = data and data.lines
        if list then
            for _, line in ipairs(list) do Append(lines, line.leftText) end
        end
    else
        scanner = scanner or CreateFrame("GameTooltip", "HastesSuperTweaksScanTooltip", nil, "GameTooltipTemplate")
        scanner:SetOwner(WorldFrame, "ANCHOR_NONE")
        scanner[setter](scanner, ...)
        for i = 1, scanner:NumLines() do
            local line = _G["HastesSuperTweaksScanTooltipTextLeft" .. i]
            Append(lines, line and line:GetText())
        end
        scanner:Hide()
    end
    return lines
end

-- The lines of an item's tooltip, or nil while the game hasn't loaded it.
function ns.ItemTooltipLines(itemID)
    local lines = TooltipLines(C_TooltipInfo and C_TooltipInfo.GetItemByID, "SetItemByID", itemID)
    return #lines > 1 and lines or nil
end

-- The lines of the tooltip for the item in a bag slot, which also tell what's true of that copy (soulbound, how long
-- it can still be traded), or nil.
function ns.BagItemTooltipLines(bag, slot)
    local lines = TooltipLines(C_TooltipInfo and C_TooltipInfo.GetBagItem, "SetBagItem", bag, slot)
    return #lines > 1 and lines or nil
end

-- True while chat is locked down (in some instances): the game then hides what's said, and who is in your
-- communities, from addons.
function ns.ChatLockdown()
    return C_ChatInfo ~= nil and C_ChatInfo.InChatMessagingLockdown ~= nil and C_ChatInfo.InChatMessagingLockdown() == true
end

-- A game setting's (CVar's) value, or nil on a client without it. Internal settings aren't returned to addons' GetCVar;
-- the console's list of them has them.
function ns.ReadCVar(name)
    local value = GetCVar(name)
    if value == nil and C_CVar then
        local ok, info = pcall(C_CVar.GetCVarInfo, name)
        if ok then value = info end
    end
    return value
end

-- Whether two CVar values are the same setting ("0" and "0.000000" are).
function ns.SameCVar(a, b)
    if a == b then return true end
    local x, y = tonumber(a), tonumber(b)
    return x ~= nil and x == y
end

-- Sets a CVar. Internal ones refuse addons' SetCVar; those are set as /console sets them.
function ns.WriteCVar(name, value)
    local ok, done = pcall(SetCVar, name, value)
    if ok and done ~= false and ns.SameCVar(ns.ReadCVar(name), value) then return end
    if ConsoleExec then pcall(ConsoleExec, name .. " " .. value) end
end

-- The item link in each slot a bag frame is drawing (button -> link, false for an empty slot). Two tweaks mark bag
-- slots from the same redraw: the second to ask (`who` differs) in the same frame gets what the first read.
local slotLinks, slotsOf, slotsBy, slotsAt = {}, nil, nil, nil
function ns.SlotLinks(frame, who)
    local now = GetTime()
    if slotsAt == now and slotsOf == frame and slotsBy ~= who then
        slotsAt = nil
        return slotLinks
    end
    wipe(slotLinks)
    local GetLink = C_Container.GetContainerItemLink
    for _, button in frame:EnumerateValidItems() do
        local bag = button:GetBagID()
        slotLinks[button] = bag and GetLink(bag, button:GetID()) or false
    end
    slotsOf, slotsBy, slotsAt = frame, who, now
    return slotLinks
end

-- ns.HookBags(module, onFrame) -> bags: calls onFrame(frame) after each bag frame (every bag, and the combined bags)
-- draws its items, while module is on. Hooks can't be removed, so call it once (the first time the module is on).
-- bags is the set of frames hooked (frame -> true), to mark again those shown when settings change.
function ns.HookBags(module, onFrame)
    local bags = {}
    local function mark(frame)
        if module:IsEnabled() then onFrame(frame) end
    end
    local function hook(frame)
        if not (frame and frame.UpdateItems and frame.EnumerateValidItems) or bags[frame] then return end
        hooksecurefunc(frame, "UpdateItems", mark)
        bags[frame] = true
    end
    local frames = ContainerFrameContainer and ContainerFrameContainer.ContainerFrames
    for _, frame in ipairs(frames or {}) do hook(frame) end
    hook(ContainerFrameCombinedBags)
    return bags
end

-- ns.HasAtlas(atlas): whether the game has an atlas (Texture:SetAtlas says nothing when it doesn't).
function ns.HasAtlas(atlas)
    return C_Texture.GetAtlasInfo(atlas) ~= nil
end

-- ns.GameShows(frame, visible): whether a game frame shows (IsShown, or IsVisible with visible) and isn't faded out:
-- nameplate addons hide or fade the game's nameplate frames to draw their own. When the game hides that from addons,
-- it's taken to show.
function ns.GameShows(frame, visible)
    local shown
    if visible then shown = frame:IsVisible() else shown = frame:IsShown() end
    if IsSecret(shown) then return true end
    if not shown then return false end
    local alpha = frame:GetAlpha()
    return IsSecret(alpha) or alpha > 0
end

-- Registers the module's events while it is on and calls handler(module, event, ...) for them. An event this client
-- doesn't have is skipped (registering it would raise an error), so a module can list each client's name for one.
-- The module's OnListen, when it has one, runs after each enable; its OnUnlisten after each disable, to drop
-- work still waiting on a timer (the events that would have ended it no longer arrive).
function ns.Listen(module, events, handler)
    function module:OnEnable()
        if not self.events then
            self.events = CreateFrame("Frame")
            self.events:SetScript("OnEvent", function(_, event, ...) handler(self, event, ...) end)
        end
        for _, event in ipairs(events) do pcall(self.events.RegisterEvent, self.events, event) end
        if self.OnListen then self:OnListen() end
    end
    function module:OnDisable()
        if self.events then self.events:UnregisterAllEvents() end
        if self.OnUnlisten then self:OnUnlisten() end
    end
end

-- Runs fn(tooltip, data, unit) after GameTooltip is filled in for a unit, unit being the token the tooltip gives when
-- it names a unit that exists (else nil; data.guid may still say which). Both clients fill unit tooltips through the
-- tooltip data processor, which fills a cleared tooltip before its hooks run and shows (and sizes) it after them, so
-- lines added here are neither there already nor need a Show of their own. Hooks can't be removed, so fn runs only
-- while module (its owner) is on. Every fn runs from one hook, which asks the tooltip for its unit once, and not at all
-- with every owner off (unit frames redraw their tooltip five times a second); as with the game's own hooks, an error
-- in one doesn't stop the others. Callers register a frame after login, to run after other addons' login-time hooks.
local unitTooltipHooks, unitTooltipOwners = {}, {}
local function OnUnitTooltip(tip, data)
    if tip ~= GameTooltip or (tip.IsForbidden and tip:IsForbidden()) then return end
    local asked, unit
    for i = 1, #unitTooltipHooks do
        if unitTooltipOwners[i]:IsEnabled() then
            if not asked then
                asked = true
                local ok, _, token = pcall(tip.GetUnit, tip)
                if ok and not IsSecret(token) and token and UnitExists(token) then unit = token end
            end
            securecallfunction(unitTooltipHooks[i], tip, data, unit)
        end
    end
end
function ns.HookUnitTooltip(module, fn)
    local n = #unitTooltipHooks + 1
    unitTooltipHooks[n], unitTooltipOwners[n] = fn, module
    if n == 1 then TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, OnUnitTooltip) end
end

-- The first left-hand tooltip line after the title whose text contains `text` (with exact, is `text`), and that text.
-- Lines holding secret text are skipped. Line names are built once per tooltip and index, by the tooltip (false for one
-- without a name).
local lineNames = {}
function ns.FindTooltipLine(tip, text, exact)
    local names = lineNames[tip]
    if names == nil then
        local name = tip:GetName()
        names = name and { prefix = name } or false
        lineNames[tip] = names
    end
    if not names then return nil end
    local prefix = names.prefix
    for i = 2, tip:NumLines() do
        local name = names[i]
        if not name then name = prefix .. "TextLeft" .. i; names[i] = name end
        local line = _G[name]
        local current = line and line:GetText()
        if not IsSecret(current) and current and (current == text or not exact and current:find(text, 1, true)) then
            return line, current
        end
    end
end

-- Money in text, as the settings window's "Money as letters" says: "47g 21s 14c", or digits with coin icons as the game
-- writes them. size: the icons' height, to match the text (0 or nil: the text's own; WoW Forever always uses that).
-- back: inside a colored text, its color code, for a colored letter to go back to (color codes don't nest).
local moneyLetters, moneyListeners, coinIcons = false, {}, {}
local function CoinIcons(size)
    local icons = coinIcons[size]
    if not icons then
        icons = {}
        for i, coin in ipairs({ "Gold", "Silver", "Copper" }) do
            icons[i] = string.format("|TInterface\\MoneyFrame\\UI-%sIcon:%d:%d:2:0|t", coin, size, size)
        end
        coinIcons[size] = icons
    end
    return icons
end
function ns.Money(copper, size, back)
    copper = math.floor(copper or 0)
    local gold, silver = math.floor(copper / 10000), math.floor(copper / 100) % 100
    copper = copper % 100
    local g, s, c
    if moneyLetters then
        back = back or "|r"
        g, s, c = "|cffffd700g" .. back, "|cffc7c7cfs" .. back, "|cffeda55fc" .. back
    else
        local icons = CoinIcons(math.floor(size or 0))
        g, s, c = icons[1], icons[2], icons[3]
    end
    -- From the largest unit that isn't zero down, every unit, those after it with two digits: "19g 00s 00c".
    if gold > 0 then return gold .. g .. string.format(" %02d", silver) .. s .. string.format(" %02d", copper) .. c end
    if silver > 0 then return silver .. s .. string.format(" %02d", copper) .. c end
    return copper .. c
end

-- Switches all money between letters and coins: the coin widgets redraw, and so does anything that ns.OnMoneyStyle(fn)
-- asked for (text kept as written, such as built tooltip lines).
function ns.SetMoneyLetters(on)
    on = on == true
    if moneyLetters == on then return end
    moneyLetters = on
    ns.Widgets.SetMoneyLetters(on)
    for i = 1, #moneyListeners do securecallfunction(moneyListeners[i]) end
end
function ns.MoneyLetters() return moneyLetters end
function ns.OnMoneyStyle(fn) moneyListeners[#moneyListeners + 1] = fn end

-- 1.2m for millions, 12.3k from `from` (default 1000) up, and smaller values rounded. Values that would round up to
-- the next unit (999,960 to "1000.0k") take that unit.
function ns.ShortNumber(value, from)
    if value >= 999950 then return string.format("%.1fm", value / 1000000) end
    local rounded = math.floor(value + 0.5)
    if rounded >= (from or 1000) then return string.format("%.1fk", value / 1000) end
    return tostring(rounded)
end

-- ns.Clock(seconds, alwaysHours): whole seconds (the caller rounds) as "m:ss", or "h:mm:ss" from an hour on or with
-- alwaysHours.
function ns.Clock(seconds, alwaysHours)
    if alwaysHours or seconds >= 3600 then
        return string.format("%d:%02d:%02d", math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
    end
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- ns.Duration(seconds): a time left, coarsely: "2d 3h", "3h 12m", or "12m" (at least "1m"). What none left reads as is
-- the caller's.
function ns.Duration(seconds)
    local days, hours = math.floor(seconds / 86400), math.floor(seconds % 86400 / 3600)
    local minutes = math.floor(seconds % 3600 / 60)
    if days > 0 then return string.format("%dd %dh", days, hours) end
    if hours > 0 then return string.format("%dh %dm", hours, minutes) end
    return string.format("%dm", math.max(1, minutes))
end

-- A number the game hides from addons, written as ns.ShortNumber(value, 10000) writes the rest: by the game's formatter
-- (the one thing that can write it) with breakpoints for that, once a few numbers show it writes them alike; with the
-- game's own abbreviations where it doesn't.
local shortSecret -- the breakpoints, false when the formatter doesn't write them alike; nil until first asked
local SHORT_CHECKS = { 7, 999, 1234, 9999, 10000, 12345, 12399, 123456, 1234567 }
function ns.ShortSecret(value)
    if not AbbreviateNumbers then return value end
    if shortSecret == nil then
        shortSecret = false
        local options = { breakpointData = {
            { breakpoint = 1000000, abbreviation = "m", significandDivisor = 100000, fractionDivisor = 10, abbreviationIsGlobal = false },
            { breakpoint = 10000, abbreviation = "k", significandDivisor = 100, fractionDivisor = 10, abbreviationIsGlobal = false },
        } }
        local alike = true
        for _, n in ipairs(SHORT_CHECKS) do
            local ok, text = pcall(AbbreviateNumbers, n, options)
            if not ok or text ~= ns.ShortNumber(n, 10000) then alike = false; break end
        end
        if alike then shortSecret = options end
    end
    if shortSecret then return AbbreviateNumbers(value, shortSecret) end
    return AbbreviateNumbers(value)
end

-- The "|cffrrggbb" code for a color table, { r, g, b } or { r = r, g = g, b = b }. Codes are kept per table: settings
-- store a new table on every change, so a code never goes stale.
local colorCodes = setmetatable({}, { __mode = "k" })
function ns.ColorCode(color)
    local code = colorCodes[color]
    if not code then
        local r, g, b = color.r or color[1], color.g or color[2], color.b or color[3]
        code = string.format("|cff%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
        colorCodes[color] = code
    end
    return code
end

-- For a color table whose values changed (the settings window's palette, on a theme change).
function ns.ForgetColorCode(color) colorCodes[color] = nil end

-- True when a character at `level`, needing `cap` XP for the next one, can't gain XP: at the level cap (worked out as
-- the game's XP bar does), or with no XP to gain. Without arguments it asks about the player, whose XP may also be
-- turned off.
function ns.AtMaxLevel(level, cap)
    if not level then
        if IsXPUserDisabled() then return true end
        level, cap = UnitLevel("player"), UnitXPMax("player")
    end
    if (cap or 0) <= 0 then return true end
    local maxLevel = GetMaxPlayerLevel() or 60
    local expansion = GetMaxLevelForPlayerExpansion()
    if type(expansion) == "number" and expansion > 0 then maxLevel = math.min(maxLevel, expansion) end
    return level >= maxLevel
end

-- The fallback font is the game's own for this client's language (Friz Quadrata has no Cyrillic, Korean or Chinese
-- letters), used when a chosen font isn't installed.
ns.WHITE, ns.FALLBACK_FONT = "Interface\\Buttons\\WHITE8X8", STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

-- A tweak's bar texture set to "Global" (ns.GLOBAL_TEXTURE) is the settings window's "Bar texture", saved account-wide
-- (only when not the default).
ns.GLOBAL_TEXTURE, ns.DEFAULT_BAR_TEXTURE = "@global", "EUI: Atrocity"
local barTexture = ns.DEFAULT_BAR_TEXTURE
-- The LibSharedMedia name a texture setting stands for.
function ns.BarTexture(name)
    if name == ns.GLOBAL_TEXTURE then return barTexture end
    return name
end

-- A LibSharedMedia file by name, or `path` when one is set and the game knows that file.
function ns.Media(kind, name, path)
    if path and path:match("%S") then
        path = path:match("^%s*(.*%S)"):gsub("/", "\\")
        if not C_UIFileAsset or not C_UIFileAsset.IsKnownFile or C_UIFileAsset.IsKnownFile(path) then return path end
    end
    if name == ns.GLOBAL_TEXTURE then name = barTexture end
    return HST.LSM:Fetch(kind, name, true) or (kind == "font" and ns.FALLBACK_FONT or ns.WHITE)
end

-- The tweaks with a bar texture setting: those whose defaults have one, and Dungeon Timer, whose settings are Instance
-- Tracker's.
local function TextureFeatures()
    local list = {}
    for _, module in ipairs(HST:Features()) do
        local defaults = module.defaults and module.defaults.profile
        if defaults and defaults.texture ~= nil and module.db then list[#list + 1] = module end
    end
    list[#list + 1] = ns.DungeonTimer
    return list
end
local function ApplyTextures()
    for _, module in ipairs(TextureFeatures()) do
        if module:IsEnabled() and module.Apply then module:Apply() end
    end
    HST:RefreshSettings()
end

-- Sets the global bar texture; the tweaks turned on that use it draw again (apply = false at load, before any has).
function HST:SetBarTexture(name, apply)
    name = name or ns.DEFAULT_BAR_TEXTURE
    self.db.global.barTexture = name ~= ns.DEFAULT_BAR_TEXTURE and name or nil
    if barTexture == name then return end
    barTexture = name
    if apply ~= false then ApplyTextures() end
end

-- Sets every tweak's bar texture to Global (and clears a custom texture file, which would replace it).
function HST:UseGlobalTextureEverywhere()
    for _, module in ipairs(TextureFeatures()) do
        -- AceDB copies defaults into the profile, so a cleared value wouldn't fall back to its default: set it.
        local p, defaults = module.db.profile, module.defaults and module.defaults.profile
        p.texture = ns.GLOBAL_TEXTURE
        if defaults and defaults.texturePath ~= nil then p.texturePath = defaults.texturePath end
    end
    ApplyTextures()
end

-- Whole screen pixels. The screen's height is read once and again after the display changes; every frame's edges
-- (ns.CreateEdges) are laid out again, and ns.OnPixels' functions run, when the UI scale or the resolution changes
-- what a pixel is. Listened to from the first size asked for, so nothing listens while no tweak draws any.
local screenHeight, pixelWatch
local edgeSets, onPixels = {}, {}
local function PixelsChanged()
    screenHeight = nil
    for i = 1, #edgeSets do
        local edges = edgeSets[i]
        if edges.anchor then edges:Layout(edges.anchor, edges.size, edges.outside) end
    end
    for i = 1, #onPixels do onPixels[i]() end
end

-- One screen pixel in the frame's units, or nil while the game can't say.
local function Pixel(frame)
    if not pixelWatch then
        pixelWatch = CreateFrame("Frame")
        pixelWatch:RegisterEvent("UI_SCALE_CHANGED")
        pixelWatch:RegisterEvent("DISPLAY_SIZE_CHANGED")
        pixelWatch:SetScript("OnEvent", PixelsChanged)
    end
    if not screenHeight then
        local _, height = GetPhysicalScreenSize()
        -- The game can report no size while the display mode changes: the size is left as it is and asked for again.
        if not height or height <= 0 then return nil end
        screenHeight = height
    end
    local scale = frame:GetEffectiveScale()
    if scale <= 0 then return nil end
    return 768 / screenHeight / scale
end

-- A size in UI units that lands on whole screen pixels at the frame's scale: the nearest number of them, and at least
-- `n` (as PixelUtil.GetNearestPixelSize(n, scale, n) gives, without asking the game for the screen's size each time).
function ns.Pixels(frame, n)
    if n == 0 then return 0 end
    local unit = Pixel(frame)
    if not unit then return n end
    local count = math.floor(n / unit + 0.5)
    return (count < n and n or count) * unit
end

-- How thick a border of a size setting is drawn. With EllesmereUI loaded the size counts screen pixels, as EllesmereUI's
-- own border sizes do, so a border of 2 is as thick here as there at any UI scale. Without it the size is in UI units,
-- in whole pixels (ns.Pixels).
function ns.Border(frame, n)
    if n == 0 then return 0 end
    if not EllesmereUI then return ns.Pixels(frame, n) end
    local unit = Pixel(frame)
    return unit and n * unit or n
end

-- Runs `run` after the UI scale or the resolution changes what a whole screen pixel is, for what was laid out with
-- ns.Pixels.
function ns.OnPixels(run) onPixels[#onPixels + 1] = run end

-- Four edge textures for a border of `size`, drawn a whole number of screen pixels thick at the frame's scale
-- (ns.Border), so every side comes out the same; outside draws them around the anchor instead of inside it. A region in
-- edges.inside is kept to their inner sides. Laying them out, coloring or showing them again the same way is skipped
-- (tooltips redo it several times a second), so only these functions may change the textures.
function ns.CreateEdges(frame, layer)
    local edges = {}
    for i = 1, 4 do
        edges[i] = frame:CreateTexture(nil, layer or "OVERLAY")
        edges[i]:SetTexture(ns.WHITE)
    end
    function edges:Layout(anchor, size, outside)
        outside = outside and true or false
        local px = ns.Border(frame, size)
        if self.anchor == anchor and self.px == px and self.outside == outside then return end
        self.anchor, self.size, self.px, self.outside = anchor, size, px, outside
        local o = outside and px or 0
        local top, bottom, left, right = self[1], self[2], self[3], self[4]
        for i = 1, 4 do self[i]:ClearAllPoints() end
        top:SetPoint("TOPLEFT", anchor, "TOPLEFT", -o, o); top:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", o, o); top:SetHeight(px)
        bottom:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", -o, -o); bottom:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", o, -o); bottom:SetHeight(px)
        left:SetPoint("TOPLEFT", anchor, "TOPLEFT", -o, o); left:SetPoint("BOTTOMLEFT", anchor, "BOTTOMLEFT", -o, -o); left:SetWidth(px)
        right:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", o, o); right:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", o, -o); right:SetWidth(px)
        local inside = self.inside
        if inside then
            local i = px - o
            inside:SetPoint("TOPLEFT", anchor, "TOPLEFT", i, -i)
            inside:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -i, i)
        end
    end
    function edges:SetColor(r, g, b, a)
        a = a or 1
        if self.r == r and self.g == g and self.b == b and self.a == a then return end
        self.r, self.g, self.b, self.a = r, g, b, a
        for i = 1, 4 do self[i]:SetVertexColor(r, g, b, a) end
    end
    function edges:SetShown(shown)
        shown = shown and true or false
        if self.shown == shown then return end
        self.shown = shown
        for i = 1, 4 do self[i]:SetShown(shown) end
    end
    edgeSets[#edgeSets + 1] = edges
    return edges
end

-- ns.TimerBar(parent, inset): a status bar for a timer, with .bg (its background), .edges (ns.CreateEdges), and two
-- shadowed font strings: .label at its left and .time at its right, inset units in (5 unless given). Styled by
-- ns.StyleTimerBar.
function ns.TimerBar(parent, inset)
    inset = inset or 5
    local bar = CreateFrame("StatusBar", nil, parent)
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints()
    bar.bg:SetTexture(ns.WHITE)
    bar.edges = ns.CreateEdges(bar, "OVERLAY")
    local label, time = bar:CreateFontString(nil, "OVERLAY"), bar:CreateFontString(nil, "OVERLAY")
    label:SetPoint("LEFT", inset, 0)
    label:SetJustifyH("LEFT")
    label:SetShadowColor(0, 0, 0, 1)
    time:SetPoint("RIGHT", -inset, 0)
    time:SetJustifyH("RIGHT")
    time:SetShadowColor(0, 0, 0, 1)
    bar.label, bar.time = label, time
    return bar
end

local function StyleBarText(text, p, font, flags, shadow)
    ns.SetFont(text, font, p.fontSize, flags)
    text:SetShadowOffset(shadow, -shadow)
    text:SetTextColor(unpack(p.textColor))
end

-- ns.StyleTimerBar(bar, p, font, flags): gives an ns.TimerBar the look settings p choose: width, height, texture,
-- backgroundColor, border, borderColor, fontSize, textColor, and showLabel / showTime when p has them. font and flags
-- default to p.font and p.outline's. A drop shadow goes on the text only without an outline ("" flags).
function ns.StyleTimerBar(bar, p, font, flags)
    font, flags = font or ns.Media("font", p.font), flags or ns.OutlineFlags(p.outline)
    bar:SetSize(p.width, p.height)
    bar:SetStatusBarTexture(ns.Media("statusbar", p.texture))
    bar.bg:SetVertexColor(unpack(p.backgroundColor))
    bar.edges:Layout(bar, p.border, true)
    bar.edges:SetColor(unpack(p.borderColor))
    bar.edges:SetShown(p.border > 0)
    local shadow = flags == "" and 1 or 0
    StyleBarText(bar.label, p, font, flags, shadow)
    StyleBarText(bar.time, p, font, flags, shadow)
    if p.showLabel ~= nil then bar.label:SetShown(p.showLabel) end
    if p.showTime ~= nil then bar.time:SetShown(p.showTime) end
end

-- Sets a font, or the game's default font when that file can't be loaded. Setting the font a font string already
-- has is skipped (redraws set the same one over and over), so only this function may set fonts on those strings.
function ns.SetFont(fontString, font, size, flags)
    if fontString.hstFont == font and fontString.hstFontSize == size and fontString.hstFontFlags == flags then return end
    fontString.hstFont, fontString.hstFontSize, fontString.hstFontFlags = font, size, flags
    local ok, applied = pcall(fontString.SetFont, fontString, font, size, flags)
    if not (ok and applied) then fontString:SetFont(ns.FALLBACK_FONT, size, flags) end
end

-- Gives a font string a drop shadow (shadow true) or none, as EllesmereUI does: through a font object, since the game
-- draws the shadow a string's font object carries and ignores SetShadowOffset and SetShadowColor on the string. With
-- an outline a string needs none: one under an outline makes it look twice as thick. Taking the object replaces the
-- string's font, so it's set again by the next ns.SetFont; the string keeps its color.
local shadowFonts = {}
function ns.SetFontShadow(fontString, shadow)
    shadow = shadow and true or false
    if fontString.hstShadow == shadow then return end
    fontString.hstShadow = shadow
    local font = shadowFonts[shadow]
    if not font then
        font = CreateFont(shadow and "HastesSuperTweaksShadowFont" or "HastesSuperTweaksNoShadowFont")
        font:SetFont(ns.FALLBACK_FONT, 12, "")
        font:SetShadowColor(0, 0, 0, shadow and 1 or 0)
        font:SetShadowOffset(shadow and 1 or 0, shadow and -1 or 0)
        shadowFonts[shadow] = font
    end
    local r, g, b, a = fontString:GetTextColor()
    fontString:SetFontObject(font)
    fontString:SetTextColor(r, g, b, a)
    fontString.hstFont = nil
end

-- EllesmereUI's global font outline as font flags ("" is its drop shadow, Slug included as it chooses), or nil without
-- it. EllesmereUI asks for a reload when its outline changes, so callers read it when their settings apply.
function ns.EllesmereOutline()
    local eui = EllesmereUI
    if not (eui and eui.GetFontOutlineFlag) then return nil end
    local ok, flags = pcall(eui.GetFontOutlineFlag)
    if ok and type(flags) == "string" then return flags end
    return nil
end

-- Font flags for an outline setting: "EUI" follows EllesmereUI's outline (an outline without it).
function ns.OutlineFlags(outline)
    if outline ~= "EUI" then return outline end
    return ns.EllesmereOutline() or "OUTLINE"
end

-- An outline dropdown's values and sorting, with Match EllesmereUI first when it's loaded. none names "" (no outline).
function ns.OutlineChoices(none)
    local choices = { values = { [""] = none or "None", OUTLINE = "Outline", THICKOUTLINE = "Thick outline" },
        sorting = { "", "OUTLINE", "THICKOUTLINE" } }
    if ns.AddOnLoaded("EllesmereUI") then
        choices.values.EUI = "Match EllesmereUI"
        table.insert(choices.sorting, 1, "EUI")
    end
    return choices
end

-- ns.CombatFont(p): the font of a combat text setting p.font: the one chosen, or the game's combat text font (as it
-- was before Better Scrolling Combat Text changed it).
local GAME_DAMAGE_FONT = DAMAGE_TEXT_FONT
ns.GAME_DAMAGE_FONT = GAME_DAMAGE_FONT
function ns.CombatFont(p)
    if p.font ~= "" then return ns.Media("font", p.font) end
    local font = CombatTextFont and CombatTextFont:GetFont()
    return font or GAME_DAMAGE_FONT or ns.FALLBACK_FONT
end

-- The description for an Outline menu: only the Match EllesmereUI choice needs one, and only while it's offered.
function ns.OutlineDesc(slug)
    if not ns.AddOnLoaded("EllesmereUI") then return nil end
    return slug and "Match EllesmereUI follows EllesmereUI's font outline, Slug included."
        or "Match EllesmereUI follows EllesmereUI's font outline."
end

-- The text of every item objective in your quest log, finished or not: Sell Clutter keeps an item named in one, and
-- Feed Pet doesn't feed it, until the quest is turned in. Missing data is tracked separately from an empty, loaded objective list. Classic Era leaves the quests
-- under a collapsed header out of the log's entries (its count of quests has them all): hidden says some are. On WoW
-- Forever a collapsed header with no quest listed after it says the same.
function ns.QuestItemObjectives()
    local texts, missing, complete, seen = {}, {}, true, 0
    local Q = C_QuestLog or {}
    local count = Q.GetNumQuestLogEntries or GetNumQuestLogEntries
    local entries, quests = 0, 0
    if count then entries, quests = count() end
    -- folded: the header before is collapsed and no quest has followed it yet.
    local folded, unlisted = false, false
    for i = 1, entries or 0 do
        local questID, header
        if Q.GetInfo then
            local info = Q.GetInfo(i)
            if info then
                questID, header = info.questID, info.isHeader
                if header then
                    if folded then unlisted = true end
                    folded = info.isCollapsed == true
                end
            end
        elseif GetQuestLogTitle then
            local _, _, _, isHeader, _, _, _, id = GetQuestLogTitle(i)
            questID, header = id, isHeader
        end
        if not header then
            folded = false
            seen = seen + 1
            if Q.GetQuestObjectives and questID and questID > 0 then
                local objectives = Q.GetQuestObjectives(questID)
                if not objectives then complete = false; missing[#missing + 1] = questID end
                for _, objective in ipairs(objectives or {}) do
                    local text = objective.text
                    if IsSecret(text) or type(text) ~= "string" or text == "" then
                        complete = false
                        missing[#missing + 1] = questID
                    elseif objective.type == "item" then texts[#texts + 1] = text end
                end
            elseif GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
                local n = GetNumQuestLeaderBoards(i)
                if n == nil then complete = false end
                for j = 1, n or 0 do
                    local text, kind = GetQuestLogLeaderBoard(j, i)
                    if IsSecret(text) or type(text) ~= "string" or text == "" then complete = false
                    elseif kind == "item" then texts[#texts + 1] = text end
                end
            else complete = false end
        end
    end
    if folded then unlisted = true end
    return texts, complete, missing, unlisted or (not Q.GetInfo and (quests or 0) > seen)
end

-- Questie's QuestXP module, whose GetQuestLogRewardXP estimates rewards the game doesn't provide.
-- Looked up until found, then kept.
local questie
function ns.Questie()
    if not QuestieLoader then return nil end
    if not questie then
        local ok, module = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestXP")
        questie = ok and module and module.GetQuestLogRewardXP and module or nil
    end
    return questie
end

-- A quest's XP reward, shared by the XP bar and the quest log so both agree: the XP, and "game" or "questie" for
-- where it came from (Questie's is an estimate), or nil when neither knows. A positive answer from the game wins.
-- Its 0 isn't trusted: Forever answers 0 for every quest in the log, reward data loaded or not, so a positive Questie
-- estimate is used instead. Without one, 0 counts once the game has the quest's reward data; until then nothing is
-- known while the game is asked for it (ns.OnQuestRewardData says when it arrives). Questie's own 0 means it has no
-- data.
local function QuestieXP(questID)
    local estimates = ns.Questie()
    if not estimates then return nil end
    local ok, xp = pcall(estimates.GetQuestLogRewardXP, estimates, questID)
    return ok and type(xp) == "number" and xp > 0 and xp or nil
end

-- Concurrent quest requests are deduplicated. Failed loads get three attempts with backoff, then a later read
-- may start another burst after a minute. Successful loads do not request again.
-- The game says when quest data arrives (QUEST_DATA_LOAD_RESULT) for every quest anyone asks about: other addons and
-- the quest log ask for many (Questie hundreds at login). So it's listened to only while a reward is awaited, and
-- only that data is passed on, to the functions given to ns.OnQuestRewardData.
local requestedRewards, awaitedRewards, rewardListeners = {}, 0, {}
local rewardWatcher -- made with the first request
local REWARD_TIMEOUT = 15 -- seconds: a request the game never answers counts as a failed load
local RequestRewardData
local function OnRewardData(frame, _, questID, success)
    local request = requestedRewards[questID]
    if not request or not request.pending then return end
    request.pending = false
    awaitedRewards = awaitedRewards - 1
    if awaitedRewards <= 0 then frame:UnregisterAllEvents() end
    if not success then
        local delay = request.attempts < 3 and 2 ^ (request.attempts - 1) or 60
        request.retryAt = GetTime() + delay
        if request.attempts < 3 then
            C_Timer.After(delay, function() RequestRewardData(questID) end)
        end
        return
    end
    request.loaded = true
    for _, listener in ipairs(rewardListeners) do listener(questID) end
end

RequestRewardData = function(questID)
    if not (C_QuestLog and C_QuestLog.RequestLoadQuestByID) then return end
    local request = requestedRewards[questID]
    if request and (request.pending or request.loaded or GetTime() < request.retryAt) then return end
    request = request or { attempts = 0 }
    if request.attempts >= 3 then request.attempts = 0 end
    request.attempts, request.pending = request.attempts + 1, true
    request.asked = (request.asked or 0) + 1
    requestedRewards[questID] = request
    awaitedRewards = awaitedRewards + 1
    if not rewardWatcher then
        rewardWatcher = CreateFrame("Frame")
        rewardWatcher:SetScript("OnEvent", OnRewardData)
    end
    rewardWatcher:RegisterEvent("QUEST_DATA_LOAD_RESULT")
    C_QuestLog.RequestLoadQuestByID(questID)
    -- Without an answer the request would wait forever, and the event stay listened to: it's settled as failed.
    local asked = request.asked
    C_Timer.After(REWARD_TIMEOUT, function()
        if request.pending and request.asked == asked then OnRewardData(rewardWatcher, nil, questID, false) end
    end)
end

-- Calls fn(questID) when reward data ns.QuestRewardXP asked for arrives. Listeners can't be removed, so fn checks its
-- module's state.
function ns.OnQuestRewardData(fn)
    rewardListeners[#rewardListeners + 1] = fn
end

function ns.QuestRewardXP(questID)
    if not questID or questID <= 0 then return nil end
    if GetQuestLogRewardXP then
        local ok, xp = pcall(GetQuestLogRewardXP, questID)
        if ok and type(xp) == "number" then
            if xp > 0 then return xp, "game" end
            local estimate = QuestieXP(questID)
            if estimate then return estimate, "questie" end
            if HaveQuestRewardData and not HaveQuestRewardData(questID) then
                RequestRewardData(questID)
                return nil
            end
            return 0, "game"
        end
    end
    local estimate = QuestieXP(questID)
    if estimate then return estimate, "questie" end
    return nil
end

-- Options-tree builders. target() returns the table holding the value; it is looked up on every access
-- so profile switches are followed. onSet, when given, runs after each change.
function ns.With(o, extra)
    if extra then for k, v in pairs(extra) do o[k] = v end end
    return o
end

function ns.Option(target, kind, key, name, order, extra, onSet)
    local o = { type = kind, name = name, order = order }
    if kind == "color" then
        o.hasAlpha = true
        o.get = function() return unpack(target()[key]) end
        o.set = function(_, ...) target()[key] = { ... }; if onSet then onSet() end end
    else
        o.get = function() return target()[key] end
        o.set = function(_, value) target()[key] = value; if onSet then onSet() end end
    end
    return ns.With(o, extra)
end

-- ns.OptionsFor(module, onSet) -> profile, option: a settings page's getter of the module's profile, and
-- option(kind, key, name, order, extra), ns.Option on that profile running onSet after each change.
function ns.OptionsFor(module, onSet)
    local function profile() return module.db.profile end
    local function option(kind, key, name, order, extra)
        return ns.Option(profile, kind, key, name, order, extra, onSet)
    end
    return profile, option
end

-- ns.ResetPositionOption(order, reset, desc, extra): a "Reset position" button that runs reset().
function ns.ResetPositionOption(order, reset, desc, extra)
    return ns.With({ type = "execute", name = "Reset position", order = order, desc = desc,
        func = function() reset() end }, extra)
end

-- ns.BarLookOptions(option, profile, apply, order): a bar's Width, Height, Texture, Border, Border color and Background
-- rows (saved as width, height, texture, border, borderColor, backgroundColor), ordered from order (1 unless given),
-- for ns.Section args (merge them with ns.With). option and profile are ns.OptionsFor's; apply runs after a texture
-- change. Adjust a row's range or disabled on the table returned.
function ns.BarLookOptions(option, profile, apply, order)
    order = order or 1
    return {
        width = option("range", "width", "Width", order, { min = 80, max = 600, step = 1 }),
        height = option("range", "height", "Height", order + 1, { min = 6, max = 60, step = 1 }),
        texture = ns.MediaOption(profile, "statusbar", "texture", "Texture", order + 2, nil, apply),
        border = option("range", "border", "Border", order + 3, { min = 0, max = 4, step = 1 }),
        borderColor = option("color", "borderColor", "Border color", order + 4,
            { disabled = function() return profile().border == 0 end }),
        backgroundColor = option("color", "backgroundColor", "Background", order + 5),
    }
end

function ns.Section(name, order, args, extra)
    return ns.With({ type = "group", inline = true, name = name, order = order, args = args }, extra)
end

-- Options for a module whose settings fit one page with one section.
function ns.OnePage(name, sectionKey, sectionName, args)
    return { name = name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = { [sectionKey] = ns.Section(sectionName, 1, args) } },
    } }
end

-- Calls handler(module) after every profile switch, copy and reset; handler may be a method name. A switch to the
-- character's own profile in HST:OnEnable comes before the modules' OnEnable, which applies the profile anyway: a
-- module that's on skips it, since its handler may need what OnEnable sets up.
function ns.OnProfile(module, handler)
    local apply = type(handler) == "string" and function() module[handler](module) end or function() handler(module) end
    local function run()
        if HST.loginSwitch and module:IsEnabled() then return end
        apply()
    end
    for _, event in ipairs({ "OnProfileChanged", "OnProfileCopied", "OnProfileReset" }) do
        module.db.RegisterCallback(module, event, run)
    end
end

-- Gives a module the settings page build(module) returns. It is built the first time something asks for it
-- (module.info.options()), usually the settings window, and kept as module.options: most sessions never open settings,
-- and the pages' tables and functions are a good share of this addon's memory.
function ns.LazyOptions(module, build)
    module.info.options = function()
        if not module.options then module.options = build(module) end
        return module.options
    end
end

-- Gives a module profile settings with these defaults and the settings page options(module) builds (see
-- ns.LazyOptions). onProfile, when given, runs after every profile switch, copy and reset (see ns.OnProfile).
function ns.Configure(module, defaults, options, onProfile)
    module.defaults = { profile = defaults }
    ns.LazyOptions(module, options)
    function module:OnInitialize()
        self.db = HST.db:RegisterNamespace(self:GetName(), self.defaults)
        if onProfile then ns.OnProfile(self, onProfile) end
    end
end

-- Select values (name = name) and sorted order for LibSharedMedia entries of a kind; blank, when given,
-- labels an extra "" entry listed first, and global adds "Global" (ns.GLOBAL_TEXTURE) after it. Media is never
-- unregistered, so a list only changes when it grows.
local mediaChoices = {}
function ns.MediaChoices(kind, blank, global)
    local names = HST.LSM:List(kind) or {}
    local id = (blank and (kind .. ":blank:" .. blank) or kind) .. (global and ":global" or "")
    local cached = mediaChoices[id]
    if not cached or cached.count ~= #names then
        cached = { count = #names, values = {}, order = {} }
        if blank then cached.values[""], cached.order[1] = blank, "" end
        if global then
            cached.values[ns.GLOBAL_TEXTURE], cached.order[#cached.order + 1] = "Global", ns.GLOBAL_TEXTURE
        end
        for _, name in ipairs(names) do
            cached.values[name] = name
            cached.order[#cached.order + 1] = name
        end
        mediaChoices[id] = cached
    end
    return cached.values, cached.order
end

function ns.MediaOption(target, kind, key, name, order, extra, onSet, blank)
    local o = ns.Option(target, "select", key, name, order, extra, onSet)
    o.mediaKind = kind -- the settings window previews fonts in the list
    -- A tweak's bar texture can follow the global one.
    local global = kind == "statusbar"
    o.values = function() return (ns.MediaChoices(kind, blank, global)) end
    o.sorting = function() return select(2, ns.MediaChoices(kind, blank, global)) end
    return o
end

-- The settings window (Settings/Panel.lua) replaces these once loaded.
function HST:OpenSettings() end
function HST:RefreshSettings() end
function HST:ToggleSettings() end
function HST:PaintSettingsPip() end
function HST:ResetSettingsWindow() end
function HST:ApplyCpuGraph() end
function HST:CanShowCpuGraph() return false end

-- Addon compartment (minimap addon menu) entry.
function HastesSuperTweaks_OnAddonCompartmentClick()
    HST:ToggleSettings()
end
