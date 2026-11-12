-- Hide Warlock Pet Chatter: hides what warlock demons say (imps, voidwalkers, succubi, felhunters, felguards,
-- infernals, doomguards), yours and other players', in the chat box and in the speech bubbles over their heads.
-- A demon is told by the creature ID in its GUID; the answer is kept per GUID. Speech bubbles are found the frame after
-- the message, by their text, and hidden; a bubble the game reuses for someone else is shown again. In dungeons and
-- raids the game keeps bubbles and some GUIDs from addons, so some chatter may still show there.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret

local P = HST:NewFeature("PetChatter", {
    name = "Hide Warlock Pet Chatter", category = "social", order = 2.6,
    summary = "Hides what warlock pets say, in chat and over their heads.",
    description = "Hides what warlock demons say, yours and other players', in the chat box and in speech bubbles.",
})
ns.PetChatter = P

-- Warlock demons by creature ID: imp, felhunter, voidwalker, succubus, felguard, infernal, doomguard, incubus.
local DEMONS = { [416] = true, [417] = true, [1860] = true, [1863] = true, [17252] = true, [89] = true,
    [11859] = true, [185317] = true }
local CHAT_EVENTS = { "CHAT_MSG_MONSTER_SAY", "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_EMOTE",
    "CHAT_MSG_MONSTER_WHISPER", "CHAT_MSG_MONSTER_PARTY" }
-- Events that can put someone else's words in a bubble the game reuses.
local BUBBLE_EVENTS = { "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER",
    "CHAT_MSG_MONSTER_SAY", "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_PARTY" }

local known, knownCount = {}, 0 -- GUID: whether it's a demon
local function IsDemon(guid)
    if IsSecret(guid) or type(guid) ~= "string" then return false end
    local demon = known[guid]
    if demon ~= nil then return demon end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    demon = (kind == "Pet" or kind == "Creature") and DEMONS[tonumber(id)] or false
    if knownCount >= 200 then wipe(known); knownCount = 0 end
    known[guid], knownCount = demon, knownCount + 1
    return demon
end

-- The chat box: runs once for every chat window showing the message.
local function Filter(_, _, _, ...)
    return IsDemon((select(11, ...)))
end
local AddFilter = ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
local RemoveFilter = ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter or ChatFrame_RemoveMessageEventFilter

---------------------------------------------------------------------------
-- Speech bubbles
---------------------------------------------------------------------------
local wanted = {}  -- text: true, demon lines whose bubble is still to be found
local hidden = {}  -- a bubble's content frame: the text it was hidden for
local SCAN_FRAMES = 5 -- frames a demon's line is looked for before giving up
local scanner, framesLeft

local function BubbleText(bubble)
    local holder = bubble:GetChildren()
    local text = holder and holder.String and holder.String:GetText()
    if IsSecret(text) then text = nil end
    return holder, text
end

local function Scan()
    local bubbles = C_ChatBubbles and C_ChatBubbles.GetAllChatBubbles and C_ChatBubbles.GetAllChatBubbles(false)
    if not bubbles then return end
    for _, bubble in ipairs(bubbles) do
        local holder, text = BubbleText(bubble)
        if holder then
            local was = hidden[holder]
            if text and wanted[text] then
                wanted[text] = nil
                if was == nil then holder:Hide() end
                hidden[holder] = text
            elseif was ~= nil and was ~= text then
                -- Reused for someone else.
                hidden[holder] = nil
                holder:Show()
            end
        end
    end
end

local function OnUpdate()
    Scan()
    framesLeft = framesLeft - 1
    if framesLeft <= 0 or not next(wanted) and not next(hidden) then
        wipe(wanted)
        scanner:SetScript("OnUpdate", nil)
    end
end

local function StartScan()
    framesLeft = SCAN_FRAMES
    scanner:SetScript("OnUpdate", OnUpdate)
end

local function OnEvent(_, event, text, ...)
    if event:find("^CHAT_MSG_MONSTER_") and IsDemon((select(11, ...))) then
        if not IsSecret(text) and type(text) == "string" then
            wanted[text] = true
            StartScan()
        end
    elseif next(hidden) then
        StartScan()
    end
end

function P:OnEnable()
    if not scanner then
        scanner = CreateFrame("Frame")
        scanner:SetScript("OnEvent", OnEvent)
    end
    for _, event in ipairs(BUBBLE_EVENTS) do pcall(scanner.RegisterEvent, scanner, event) end
    if AddFilter then
        for _, event in ipairs(CHAT_EVENTS) do AddFilter(event, Filter) end
    end
end

function P:OnDisable()
    if not scanner then return end
    scanner:UnregisterAllEvents()
    scanner:SetScript("OnUpdate", nil)
    wipe(wanted)
    for holder in pairs(hidden) do holder:Show() end
    wipe(hidden)
    if RemoveFilter then
        for _, event in ipairs(CHAT_EVENTS) do RemoveFilter(event, Filter) end
    end
end
