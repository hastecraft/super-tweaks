-- Windfury Sound: a sound each time you get an extra attack, such as a Windfury proc, a lightsaber swing to start with.
-- The combat log is closed to addons on WoW Forever, so the extra attack is told by its timing: the game says when each
-- main-hand swing lands (PLAYER_SWING, with the weapon's swing time), and an extra attack lands right after the swing
-- that gave it, far sooner than any swing can come round again (parrying speeds the next swing up by 40% at most).
-- Each swing costs one clock read and a subtraction. Turned off, no event is heard.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret

local W = HST:NewFeature("WindfurySound", {
    name = "Windfury Sound", category = "sound", order = 5, enabledByDefault = false,
    summary = "Plays a lightsaber swing when you get an extra attack, such as Windfury.",
    examples = { "sound", "channel" },
    description = "Plays a sound each time you get an extra attack: Windfury, and also Sword Specialization, Hand of "
        .. "Justice and other procs that give one. Pick the lightsaber swing, one of the game's sounds, one your other "
        .. "addons share, or a sound file of your own.",
})
ns.WindfurySound = W
if not C_SwingTimer then W.info.unavailable = "This client doesn't say when you swing." end

-- A main-hand swing sooner than this share of the weapon's swing time after the one before is an extra attack.
W.EARLY = 0.4
-- Seconds before the sound can play again, so extra attacks landing together play once.
local THROTTLE = 0.15
local MAIN_HAND = Enum and Enum.PlayerSwingType and Enum.PlayerSwingType.MainHand or 0

-- The game's sounds offered, by their SOUNDKIT names, and what to call them; then the sounds other addons share
-- through LibSharedMedia (this addon shares the lightsaber there too), then a file of your own.
local GAME_SOUNDS = {
    { "RAID_WARNING", "Raid warning" },
    { "READY_CHECK", "Ready check" },
    { "MAP_PING", "Map ping" },
    { "ALARM_CLOCK_WARNING_3", "Alarm clock" },
    { "LOOT_WINDOW_COIN_SOUND", "Coins" },
    { "UI_WORLDQUEST_COMPLETE", "World quest complete" },
}
local CUSTOM = "custom"
local CHANNELS = { Master = "Master", SFX = "Sound effects", Ambience = "Ambience", Music = "Music", Dialog = "Dialog" }
local CHANNEL_ORDER = { "Master", "SFX", "Ambience", "Music", "Dialog" }

ns.Configure(W, { sound = "Lightsaber", file = "", channel = "Master" }, function(m) return m:BuildOptions() end)

---------------------------------------------------------------------------
-- The sound
---------------------------------------------------------------------------
local function Channel(p) return CHANNELS[p.channel] and p.channel or "Master" end

-- A file of your own as the game takes it: inside the game's folder, with backslashes. A path with no folder is taken
-- to be in Interface\AddOns.
local function CustomFile(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("^[\"']", ""):gsub("[\"']$", ""):gsub("/", "\\")
    if text == "" then return nil end
    -- A full path from Windows: what's after the game's Interface folder.
    local inside = text:match("[\\](Interface\\.+)$")
    if inside then text = inside end
    if not text:lower():find("^interface\\") then text = "Interface\\AddOns\\" .. text end
    return text
end

-- Plays the chosen sound; returns the game's handle for it, to stop it.
local function Play(p)
    local key = p.sound
    if key == "" then return nil end
    local channel = Channel(p)
    local file
    if key == CUSTOM then
        file = CustomFile(p.file)
    else
        local kit = SOUNDKIT and SOUNDKIT[key]
        if kit then
            local _, handle = PlaySound(kit, channel, true)
            return handle
        end
        file = HST.LSM:Fetch("sound", key, true)
        if file == 1 then file = nil end -- LibSharedMedia's None
    end
    if not file then return nil end
    local _, handle = PlaySoundFile(file, channel)
    return handle
end

-- The sound menu's choices (key = name) and order. Media is never unregistered, so it changes only as sounds are added.
local choices = { count = -1 }
local function SoundChoices()
    local names = HST.LSM:List("sound") or {}
    if choices.count ~= #names then
        local values, order = { Lightsaber = "Lightsaber" }, { "Lightsaber" }
        for _, sound in ipairs(GAME_SOUNDS) do
            if SOUNDKIT and SOUNDKIT[sound[1]] then values[sound[1]] = sound[2]; order[#order + 1] = sound[1] end
        end
        for _, name in ipairs(names) do
            if name ~= "None" and name ~= "" and not values[name] then values[name] = name; order[#order + 1] = name end
        end
        values[CUSTOM] = "A file of your own"
        order[#order + 1] = CUSTOM
        choices.count, choices.values, choices.order = #names, values, order
    end
    return choices.values, choices.order
end

-- Play sample: the chosen sound, stopping the one played before.
function W:Sample()
    if self.sampling and StopSound then StopSound(self.sampling) end
    self.sampling = Play(self.db.profile)
    if not self.sampling and self.db.profile.sound == CUSTOM then
        HST:Print("The game couldn't play that file. Put it in your Interface\\AddOns folder, as .ogg or .mp3, and "
            .. "restart the game once so it finds it.")
    end
end

---------------------------------------------------------------------------
-- Swings
---------------------------------------------------------------------------
local lastSwing, lastPlayed = -math.huge, -math.huge

ns.Listen(W, { "PLAYER_SWING" }, function(self, _, duration, kind)
    if IsSecret(kind) or kind ~= MAIN_HAND or IsSecret(duration) or type(duration) ~= "number" then return end
    local now = GetTime()
    local early = now - lastSwing < duration * W.EARLY
    lastSwing = now
    if early and now - lastPlayed >= THROTTLE then
        lastPlayed = now
        Play(self.db.profile)
    end
end)

function W:OnUnlisten()
    lastSwing = -math.huge
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
function W:BuildOptions()
    local function profile() return W.db.profile end
    local function option(kind, key, name, order, extra) return ns.Option(profile, kind, key, name, order, extra) end
    local function custom() return W.db.profile.sound == CUSTOM end
    return ns.OnePage(W.info.name, "sound", "Settings", {
        sound = option("select", "sound", "Sound", 1, {
            values = function() return (SoundChoices()) end,
            sorting = function() return select(2, SoundChoices()) end }),
        file = option("input", "file", "Sound file", 2, { width = "full", hidden = function() return not custom() end,
            desc = "An .ogg or .mp3 in your Interface\\AddOns folder, such as MySounds\\windfury.ogg. The game finds "
                .. "new files only after a restart." }),
        sample = { type = "execute", name = "Play sample", order = 3, func = function() W:Sample() end },
        channel = option("select", "channel", "Sound channel", 4, { values = CHANNELS, sorting = CHANNEL_ORDER,
            desc = "Which of the game's volume settings the sound follows. Master plays it even with sound effects "
                .. "turned off." }),
    })
end
