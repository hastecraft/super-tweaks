-- Better Tooltips: a health bar under unit tooltips, class-colored borders, a "<Guild> Rank" line, and the faction as a
-- see-through logo in the corner (or its line in its faction's color).
-- Works on Blizzard's tooltip and on skinned ones (EllesmereUI and others).
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local T = HST:NewFeature("Tooltip", {
    name = "Better Tooltips", category = "interface", order = 1, command = "tooltip",
    summary = "Health bars, class borders and guild info on tooltips.",
    examples = { "healthBar", { "barText", "Health text" }, "classBorder", { "guildLine", "Guild line" }, "guildNotes" },
    essentials = { "healthBar", { "barText", "Health text" }, "colorBy", "classBorder",
        { "guildLine", "Guild line" }, "guildNotes", "classFirst" },
    description = "Adds a health bar under player and mob tooltips, colors the border by class, shows guild ranks and "
        .. "notes, and turns the Alliance and Horde line into a faction logo.",
})
ns.Tooltip = T
local WHITE = ns.WHITE
local floor, max, min = math.floor, math.max, math.min

ns.Configure(T, {
    healthBar = true, barText = "VALUE", colorBy = "CLASS", healthColor = { 0.2, 0.8, 0.2, 1 },
    barHeight = 8, barGap = 2, texture = ns.GLOBAL_TEXTURE, font = "Inter Semi Bold", fontSize = 10, outline = "OUTLINE",
    backgroundColor = { 0.035, 0.045, 0.06, 0.9 }, barBorderColor = { 0, 0, 0, 1 }, barBorderSize = 1,
    classFirst = true, classBorder = true, reactionBorder = false, borderSize = 1,
    guildLine = true, guildRank = true, highlightGuild = true, guildNotes = true, officerNotes = true,
    guildColor = { 0.25, 1, 0.25, 1 }, ownGuildColor = { 0.4, 0.8, 1, 1 }, rankColor = { 0.7, 0.7, 0.7, 1 },
    factionStyle = "LOGO", logoAlpha = 0.35, logoSize = 32, factionIcon = true, allianceColor = { 0.3, 0.55, 1, 1 }, hordeColor = { 1, 0.2, 0.2, 1 },
}, function(m) return m:BuildOptions() end, "Apply")
T.info.preview = function(frame) return T:DrawPreview(frame) end

-- Profiles from before the Color choice turned class colors off with classColors = false: that's One color now. Those
-- from before the faction logo turned the faction line off with factionLine = false: that's the game's line now.
function T:Migrate()
    local p = self.db.profile
    if p.classColors ~= nil then
        if p.classColors == false then p.colorBy = "CUSTOM" end
        p.classColors = nil
    end
    if p.factionLine ~= nil then
        if p.factionLine == false then p.factionStyle = "NONE" end
        p.factionLine = nil
    end
end
local Initialize = T.OnInitialize
function T:OnInitialize()
    Initialize(self)
    self:Migrate()
end

local IsSecret, Hex = ns.IsSecret, ns.ColorCode
local Border, CreateEdges = ns.Border, ns.CreateEdges
-- The health bar follows its unit by the game's health events when the tooltip names it by a token they come with (see
-- HANDOFF). Otherwise (the mouseover) it reads the unit's health every POLL seconds while it shows, and what colors it
-- (whether a mob is tapped, its reaction) every RECOLOR_EVERY readings. Guild notes are read from the roster at most
-- every NOTES_EVERY seconds, NOTES_CHUNK members a frame.
T.POLL, T.RECOLOR_EVERY, T.NOTES_EVERY, T.NOTES_CHUNK = 0.1, 5, 300, 25

-- Unit tokens the game sends health events for, each with the event after which it may name another unit (true for
-- "player", which never does). Other tokens ("mouseover", soft targets) are false: their units are polled. Worked out
-- once per token.
local HANDOFF = setmetatable({}, { __index = function(list, token)
    local event = false
    if token == "player" then
        event = true
    elseif token == "target" then
        event = "PLAYER_TARGET_CHANGED"
    elseif token == "focus" then
        event = "PLAYER_FOCUS_CHANGED"
    elseif token:find("^nameplate%d+$") then
        event = "NAME_PLATE_UNIT_REMOVED"
    elseif token:find("^party%d$") or token:find("^raid%d+$") then
        event = "GROUP_ROSTER_UPDATE"
    end
    list[token] = event
    return event
end })

-- Colored by health: red when low, yellow at half, green when full, blended in between. While the game hides health,
-- it colors the bar itself through a curve with the same three points (see SecretHealthColor).
local function HealthColor(fraction)
    if fraction < 0.5 then return 1, fraction * 2, 0, 1 end
    return (1 - fraction) * 2, 1, 0, 1
end

-- Reads what stays the same about the unit a tooltip shows: whether it's a player (nil when the game hides that),
-- its class color, guild, rank, whether it's in your guild (nil when that can't be told) and its name in the guild
-- roster. A unit frame redraws its tooltip five times a second and the health bar is read ten times a second, so
-- these are read once per unit, told apart by its GUID, and again after your guild's roster changes. A unit whose GUID
-- the game hides is read on every redraw. So is the guild of a player who shows none: a player just come into view
-- may have no guild or name yet (the game is still asking the server for them), which looks the same.
local UNKNOWN_NAME = UNKNOWNOBJECT
local FACTIONS = { Alliance = true, Horde = true }
-- Each faction's logo, for the tooltip's corner and its line: the flat PvP emblem of the game's unit frames where the
-- client has it (WoW Forever), else the classic PvP flag trimmed to its emblem. Worked out once per faction, with its
-- width per height.
local LOGOS = setmetatable({}, { __index = function(list, faction)
    local atlas = "UI-HUD-UnitFrame-Player-PVP-" .. faction .. "Icon"
    local info = C_Texture.GetAtlasInfo(atlas)
    local logo
    if info and info.width and info.height and info.height > 0 then
        logo = { atlas = atlas, aspect = info.width / info.height }
    else
        logo = { file = "Interface\\TargetingFrame\\UI-PVP-" .. faction, aspect = 1 }
    end
    list[faction] = logo
    return logo
end })
-- Puts a faction's logo on a texture; returns its width per height.
local function SetLogo(texture, faction)
    local logo = LOGOS[faction]
    if logo.atlas then
        texture:SetAtlas(logo.atlas)
    else
        texture:SetTexture(logo.file)
        texture:SetTexCoord(0, 0.65625, 0, 0.65625)
    end
    return logo.aspect
end
-- A faction's logo as text markup, size pixels tall.
local function LogoMarkup(faction, size)
    local logo = LOGOS[faction]
    if logo.atlas then return "|A:" .. logo.atlas .. ":" .. size .. ":" .. floor(size * logo.aspect + 0.5) .. "|a" end
    return "|T" .. logo.file .. ":" .. size .. ":" .. size .. ":0:0:64:64:0:42:0:42|t"
end
function T:ReadUnit(unit, guid)
    if not guid or guid ~= self.readGuid then
        self.readGuid = guid
        local isPlayer = UnitIsPlayer(unit)
        if IsSecret(isPlayer) then isPlayer = nil else isPlayer = isPlayer and true or false end
        self.isPlayer, self.classColor, self.guildRead = isPlayer, nil, false
        self.guildName, self.guildRank, self.guildRealm, self.myGuild, self.rosterName = nil, nil, nil, nil, nil
        -- Its faction: Alliance or Horde (nil for none, or when the game hides it), and that faction's name as shown.
        local faction, factionName = UnitFactionGroup(unit)
        if IsSecret(faction) or IsSecret(factionName) or not FACTIONS[faction] or type(factionName) ~= "string" then
            faction, factionName = nil, nil
        end
        self.faction, self.factionName = faction, factionName
        self.className, self.raceName = nil, nil
        if isPlayer ~= false then
            local className, class = UnitClass(unit)
            self.classColor = not IsSecret(class) and class and RAID_CLASS_COLORS[class] or nil
            local race = UnitRace(unit)
            if not IsSecret(className) and not IsSecret(race) and type(className) == "string" and type(race) == "string"
                and className ~= "" and race ~= "" then
                self.className, self.raceName = className, race
            end
        end
    end
    if self.guildRead or self.isPlayer == false then return end
    local guild, rank, _, realm = GetGuildInfo(unit)
    if IsSecret(guild) or IsSecret(rank) or not guild or guild == "" then return end
    self.guildName, self.guildRank = guild, rank
    -- WoW Forever gives a server's internal name here, and names there are unique across the region anyway.
    self.guildRealm = not ns.RegionalNames() and not IsSecret(realm) and realm ~= "" and realm or nil
    if UnitIsInMyGuild then
        local mine = UnitIsInMyGuild(unit)
        if not IsSecret(mine) then self.myGuild = mine and true or false end
    end
    -- The roster name is only needed for someone who may be in your guild (see AddNotes).
    if self.myGuild ~= false then
        local name, server = UnitName(unit)
        if not IsSecret(name) and not IsSecret(server) and name and name ~= UNKNOWN_NAME then
            -- On WoW Forever the second part is a surname, and the roster is looked up by the whole name (see GuildNotes).
            if ns.RegionalNames() then self.rosterName = ns.NameKey(ns.FullName(name, server))
            else self.rosterName = (server and server ~= "") and (name .. "-" .. server) or name end
        end
    end
    self.guildRead = guid ~= nil and (self.myGuild == false or self.rosterName ~= nil)
end

-- The color for the tooltip's unit: a player's class color; with reaction, an NPC's reaction color (grey when tapped
-- by someone else).
function T:UnitColor(reaction)
    local isPlayer = self.isPlayer
    if isPlayer then
        local c = self.classColor
        if c then return c.r, c.g, c.b end
        return nil
    end
    if isPlayer == nil or not reaction then return nil end
    local unit = self.unit
    local tapped = UnitIsTapDenied and UnitIsTapDenied(unit)
    if not IsSecret(tapped) and tapped then return 0.6, 0.6, 0.6 end
    local standing = UnitReaction(unit, "player")
    local c = not IsSecret(standing) and standing and FACTION_BAR_COLORS and FACTION_BAR_COLORS[standing]
    if c then return c.r, c.g, c.b end
end

-- The unit of a tooltip that gives no token for it: on some frames the token is hidden, but the GUID matches the
-- mouseover unit.
function T:MouseoverUnit(data)
    local guid = data and data.guid
    if IsSecret(guid) or not guid or not UnitExists("mouseover") then return nil end
    local mouseover = UnitGUID("mouseover")
    if not IsSecret(mouseover) and mouseover == guid then return "mouseover" end
end

function T:CreateFrames()
    local tip = GameTooltip
    local bar = CreateFrame("StatusBar", nil, tip)
    self.bar = bar
    bar:SetMinMaxValues(0, 1)
    bar:Hide()
    bar.background = bar:CreateTexture(nil, "BACKGROUND")
    bar.background:SetAllPoints(bar)
    bar.background:SetTexture(WHITE)
    bar.edges = CreateEdges(bar)
    bar.text = bar:CreateFontString(nil, "OVERLAY")
    bar.text:SetPoint("CENTER", bar, "CENTER", 0, 0)
    self.shownColor, self.savedBorder, self.guildText, self.factionText, self.levelText = {}, {}, {}, {}, {}
    local waited, polls = 0, 0
    self.poll = function(_, elapsed)
        waited = waited + elapsed
        if waited < self.POLL then return end
        waited, polls = 0, polls + 1
        self:UpdateHealth(polls % self.RECOLOR_EVERY == 0)
    end
    bar:SetScript("OnUpdate", self.poll)
    bar:SetScript("OnEvent", function(_, event, token) self:OnHealthEvent(event, token) end)
end

function T:Apply()
    self:Migrate() -- a profile switched to may be from before the Color choice or the faction logo
    self.classFor = nil -- where the class line is is looked for again (see FormatLevel)
    -- The faction line is made again, with the tooltip's font read again: a setting here can change it.
    if self.factionText then self.factionText.name, self.factionText.size = nil, nil end
    if not (self.bar and self:IsEnabled()) then return end
    local p, bar, tip = self.db.profile, self.bar, GameTooltip
    local px = Border(bar, p.barBorderSize)
    bar:ClearAllPoints()
    -- Inset by the border so the bar's outer edge lines up with the tooltip's.
    bar:SetPoint("TOPLEFT", tip, "BOTTOMLEFT", px, -(p.barGap + px))
    bar:SetPoint("TOPRIGHT", tip, "BOTTOMRIGHT", -px, -(p.barGap + px))
    bar:SetHeight(p.barHeight)
    bar:SetFrameLevel(tip:GetFrameLevel() + 2)
    bar:SetStatusBarTexture(ns.Media("statusbar", p.texture))
    -- Colored again with the new texture, and redrawn: colored by health, the color comes with the reading.
    wipe(self.shownColor)
    self.shownCurrent, self.shownText = nil, nil
    bar.background:SetVertexColor(unpack(p.backgroundColor))
    bar.edges:Layout(bar, p.barBorderSize, true)
    bar.edges:SetColor(unpack(p.barBorderColor))
    bar.edges:SetShown(p.barBorderSize > 0)
    ns.SetFont(bar.text, ns.Media("font", p.font), p.fontSize, ns.OutlineFlags(p.outline))
    bar.text:SetShadowColor(0, 0, 0, 0.9)
    bar.text:SetShadowOffset(1, -1)
    bar.text:SetShown(p.barText ~= "NONE")
    self:LayoutLogo()
    self:UpdateScreenClamp()
    self:UpdateBlizzardBar()
    if self.unit then self:UpdateBorder(); self:ShowBar() end
end

-- Keeps the bar on screen: the tooltip is clamped to the screen, and this extends its clamp area over the bar.
function T:UpdateScreenClamp()
    local tip = GameTooltip
    if self:IsEnabled() and self.db.profile.healthBar then
        if not self.clamp then self.clamp = { tip:GetClampRectInsets() } end
        local p = self.db.profile
        local left, right, top, bottom = unpack(self.clamp)
        tip:SetClampRectInsets(left, right, top, min(bottom, 0) - (p.barGap + p.barHeight + 2 * Border(self.bar, p.barBorderSize)))
    elseif self.clamp then
        tip:SetClampRectInsets(unpack(self.clamp))
        self.clamp = nil
    end
end

-- Blizzard's own tooltip health bar is hidden while ours is on.
function T:UpdateBlizzardBar()
    local blizzard = GameTooltipStatusBar
    if not blizzard then return end
    if self:IsEnabled() and self.db.profile.healthBar then
        if self.blizzardAlpha == nil then self.blizzardAlpha = blizzard:GetAlpha() end
        blizzard:SetAlpha(0)
    elseif self.blizzardAlpha ~= nil then
        blizzard:SetAlpha(self.blizzardAlpha)
        self.blizzardAlpha = nil
    end
end

-- True while Blizzard's border art is what the tooltip shows (no skin has hidden or emptied it).
local function EdgeVisible(edge)
    return edge:IsShown() and edge:GetAlpha() > 0.05 and (edge:GetTexture() or (edge.GetAtlas and edge:GetAtlas())) ~= nil
end
local function NativeBorder(slice)
    if not (slice and slice.SetBorderColor and slice:IsShown() and slice:GetAlpha() > 0.05) then return false end
    local edge = slice.TopEdge
    if not edge then return true end
    local ok, visible = pcall(EdgeVisible, edge)
    return not ok or visible
end

-- Colors Blizzard's border when it is showing, or draws our own edges over a skinned tooltip.
function T:UpdateBorder()
    local tip, p = GameTooltip, self.db.profile
    local r, g, b
    if self.unit and self:IsEnabled() and p.classBorder then r, g, b = self:UnitColor(p.reactionBorder) end
    local slice = tip.NineSlice
    if slice and slice.SetBorderColor then
        -- The color it had is kept in one table, refilled each time: every tooltip refresh clears and recolors it.
        local saved = self.savedBorder
        if r then
            if not self.borderSaved then
                if slice.GetBorderColor then saved[1], saved[2], saved[3], saved[4] = slice:GetBorderColor()
                else saved[1], saved[2], saved[3], saved[4] = 1, 1, 1, 1 end
                self.borderSaved = true
            end
            slice:SetBorderColor(r, g, b, 1)
        elseif self.borderSaved then
            slice:SetBorderColor(saved[1], saved[2], saved[3], saved[4])
            self.borderSaved = false
        end
    end
    local overlay = self.overlay
    if r and not NativeBorder(slice) then
        -- Drawn over tooltip skins that replace Blizzard's border; made the first time one does.
        if not overlay then
            overlay = CreateFrame("Frame", nil, tip)
            overlay:SetAllPoints(tip)
            overlay.edges = CreateEdges(overlay)
            self.overlay = overlay
        end
        overlay:SetFrameLevel(tip:GetFrameLevel() + 10)
        overlay.edges:Layout(overlay, p.borderSize, false)
        overlay.edges:SetColor(r, g, b, 1)
        overlay.edges:SetShown(true)
    elseif overlay then
        overlay.edges:SetShown(false)
    end
end

-- guid, when given, is the unit's, just read.
function T:ShowBar(guid)
    if self.db.profile.healthBar and self.unit then
        self.bar:Show()
        self:UpdateHealth(true, guid)
    else
        self.bar:Hide()
        self:Watch(nil)
    end
end

-- Follows the unit shown by the health events of its token, one HANDOFF says the game sends them for, or by polling it
-- (token nil). The events are registered on the bar and kept while a unit frame redraws its tooltip (cleared, then
-- filled in again with the same unit); the tooltip hiding or showing another unit drops them.
function T:Watch(token)
    local old, bar = self.watched, self.bar
    if token == old then return end
    self.watched = token
    if not token then
        bar:UnregisterAllEvents()
        bar:SetScript("OnUpdate", self.poll)
        return
    end
    bar:RegisterUnitEvent("UNIT_HEALTH", token)
    bar:RegisterUnitEvent("UNIT_MAXHEALTH", token)
    bar:RegisterUnitEvent("UNIT_FACTION", token) -- reaction, and a mob becoming tapped
    local before, after = old and HANDOFF[old], HANDOFF[token]
    if before ~= after then
        if type(before) == "string" then bar:UnregisterEvent(before) end
        if type(after) == "string" then bar:RegisterEvent(after) end
    end
    if not old then bar:SetScript("OnUpdate", nil) end
end

-- The unit shown changed health or what colors it, or its token may name another unit now (a new target or focus, a
-- group change), which UpdateHealth tells by the GUID. A nameplate's removal is sent while its token still names the
-- unit, so the unit is polled from then on, which finds it again once the nameplate is gone. An event left over from a
-- unit no longer shown drops them all.
function T:OnHealthEvent(event, token)
    if not self.unit then return self:Watch(nil) end
    if event == "UNIT_HEALTH" or event == "UNIT_MAXHEALTH" then return self:UpdateHealth(false) end
    if event ~= "NAME_PLATE_UNIT_REMOVED" then return self:UpdateHealth(true) end
    if token == self.watched then self:Watch(nil) end
end

local function Disconnected(unit)
    local connected = UnitIsConnected(unit)
    return not IsSecret(connected) and not connected
end

-- Sets the bar's color when it changed. What was set is remembered rather than read back, as the bar may hold a hidden
-- color.
function T:SetBarColor(r, g, b, a)
    local color = self.shownColor
    if color[1] == r and color[2] == g and color[3] == b and color[4] == a then return end
    color[1], color[2], color[3], color[4] = r, g, b, a
    self.bar:SetStatusBarColor(r, g, b, a)
end

-- Colored by health while the game hides health from addons: the game reads the health through a color curve itself,
-- and the bar takes the hidden color that comes back. Hidden colors can't be compared, so it's set each time, and the
-- next color that can be read is set again. The curve is made the first time it's needed; a client without curves
-- hides no health either.
local healthCurve
function T:SecretHealthColor(unit)
    if healthCurve == nil then
        healthCurve = false
        if UnitHealthPercent then
            healthCurve = C_CurveUtil.CreateColorCurve()
            if Enum.LuaCurveType then healthCurve:SetType(Enum.LuaCurveType.Linear) end
            healthCurve:AddPoint(0, CreateColor(1, 0, 0, 1))
            healthCurve:AddPoint(0.5, CreateColor(1, 1, 0, 1))
            healthCurve:AddPoint(1, CreateColor(0, 1, 0, 1))
        end
    end
    if not healthCurve then return end
    local color = UnitHealthPercent(unit, false, healthCurve)
    if IsSecret(color) or not color then return end
    self.bar:SetStatusBarColor(color:GetRGBA())
    self.shownColor[1] = nil
end

-- Reads the unit's health into the bar; with recolor, its class, reaction or one color too (colored by health, the
-- color follows every reading). guid, when given, is the unit's, just read.
function T:UpdateHealth(recolor, guid)
    local unit, bar, p = self.unit, self.bar, self.db.profile
    if not unit then return end
    -- The unit token names another unit now ("mouseover" moves on while the tooltip fades; the token the game gave, which
    -- can be "target" or a nameplate, may change hands): find the unit again by its GUID, or keep the last reading
    -- rather than show another unit (and poll until it's found, if ever). A GUID given is the one just shown.
    if not guid then
        guid = UnitGUID(unit)
        if not IsSecret(guid) and (not guid or (self.guid and guid ~= self.guid)) then
            local token = self.guid and UnitTokenFromGUID(self.guid)
            if IsSecret(token) or not token then return self:Watch(nil) end
            unit, self.unit = token, token
        end
    end
    local follow = HANDOFF[unit] and unit or nil
    if follow ~= self.watched then self:Watch(follow) end
    -- Class and reaction colors are solid; the custom color keeps its opacity, as the settings preview shows it.
    -- Set only when it changes (a mob becoming tapped, another unit, a setting).
    local byHealth = p.colorBy == "HEALTH"
    if recolor and not byHealth then
        local r, g, b, a
        if p.colorBy == "CLASS" then r, g, b = self:UnitColor(true) end
        if not r then r, g, b, a = unpack(p.healthColor) end
        self:SetBarColor(r, g, b, a or 1)
    end
    local current, maximum = UnitHealth(unit), UnitHealthMax(unit)
    local status
    local dead = UnitIsDeadOrGhost(unit)
    if not IsSecret(dead) and dead then
        local ghost = UnitIsGhost(unit)
        status, current, maximum = not IsSecret(ghost) and ghost and "Ghost" or "Dead", 0, 0
    elseif self.isPlayer and Disconnected(unit) then
        status, current, maximum = "Offline", 0, 0
    elseif IsSecret(current) or IsSecret(maximum) then
        -- Hidden values can't be compared or divided, but the bar and the game's formatters accept them.
        bar:SetMinMaxValues(0, maximum)
        self.secretRange = true
        bar:SetValue(current)
        self.shownMode, self.shownText = nil, nil
        -- A hidden color by health is a new table each time: while polled, it's taken with the other colors (every
        -- RECOLOR_EVERY readings); followed by events, every reading is a change.
        if byHealth and (recolor or self.watched) then self:SecretHealthColor(unit) end
        -- With no text shown, none is put together (on every reading, as hidden values can't be told apart).
        if p.barText == "NONE" then return end
        return self:SecretHealthText(unit, current, maximum)
    end
    -- Read ten times a second while polled: redraw only when the reading or the text mode changed. What was drawn
    -- is remembered rather than read back, since the font string may hold a hidden value.
    if current == self.shownCurrent and maximum == self.shownMax and status == self.shownStatus and p.barText == self.shownMode then return end
    self.shownCurrent, self.shownMax, self.shownStatus, self.shownMode = current, maximum, status, p.barText
    -- Back to fractions after a hidden reading set the range to its maximum.
    if self.secretRange then self.secretRange = false; bar:SetMinMaxValues(0, 1) end
    local fraction = maximum > 0 and max(0, min(1, current / maximum)) or 0
    bar:SetValue(fraction)
    -- In steps of 1%, so a little health coming back sets no new color.
    if byHealth then self:SetBarColor(HealthColor(floor(fraction * 100 + 0.5) / 100)) end
    -- Only the text shown is put together.
    local mode, text = p.barText, status
    if mode == "NONE" then return end
    if not text then
        if mode == "PERCENT" then
            text = floor(fraction * 100 + 0.5) .. "%"
        else
            text = ns.ShortNumber(current, 10000) .. " / " .. ns.ShortNumber(maximum, 10000)
            if mode == "BOTH" then text = text .. " (" .. floor(fraction * 100 + 0.5) .. "%)" end
        end
    end
    if text ~= self.shownText then self.shownText = text; bar.text:SetText(text) end
end

-- Health text from hidden values, formatted by the game (as EllesmereUI's unit frames do), as the open world's reads
-- (see ns.ShortSecret). Hidden values can't be tested, so what's shown depends only on what the game offers, never on
-- the values.
function T:SecretHealthText(unit, current, maximum)
    local text, mode = self.bar.text, self.db.profile.barText
    local canPercent = UnitHealthPercent ~= nil and CurveConstants ~= nil and CurveConstants.ScaleTo100 ~= nil
    local percent
    if canPercent and (not AbbreviateNumbers or mode == "PERCENT" or mode == "BOTH") then
        percent = UnitHealthPercent(unit, false, CurveConstants.ScaleTo100)
    end
    if not AbbreviateNumbers then
        if canPercent then text:SetFormattedText("%d%%", percent) else text:SetText("") end
    elseif mode == "PERCENT" and canPercent then
        text:SetFormattedText("%d%%", percent)
    elseif mode == "BOTH" and canPercent then
        text:SetFormattedText("%s / %s (%d%%)", ns.ShortSecret(current), ns.ShortSecret(maximum), percent)
    else
        text:SetFormattedText("%s / %s", ns.ShortSecret(current), ns.ShortSecret(maximum))
    end
end

-- "<Guild> Rank" in the chosen colors (realm and rank: nil for none). The settings preview draws it too.
local function GuildText(guild, realm, color, rank, rankColor)
    local text = Hex(color) .. "<" .. (realm and (guild .. "-" .. realm) or guild) .. ">|r"
    if rank then text = text .. " " .. Hex(rankColor) .. rank .. "|r" end
    return text
end

-- A tooltip's name line without the server after the player's name. By the unit's own name where the game says it, so a
-- surname's hyphen stays; else by what a server's internal name looks like.
local function WithoutServer(text, unit)
    local name, surname = UnitName(unit)
    if not IsSecret(name) and not IsSecret(surname) and name then
        local _, stop = text:find(ns.FullName(name, surname), 1, true)
        if stop and text:sub(stop + 1, stop + 1) == "-" then
            return text:sub(1, stop) .. text:sub(stop + 1):gsub("^%-[^%s,|]+", "")
        end
    end
    return (text:gsub("%-%a*WOW%w*", ""))
end

-- WoW Forever puts a server's internal name after the name of a player from another server, and names there are unique
-- across the region anyway. Only a line with a hyphen is looked at, and its answer is kept: unit frames redraw their
-- tooltip several times a second.
function T:FormatName(unit)
    local line = GameTooltipTextLeft1
    local current = line and line:GetText()
    if IsSecret(current) or not current or not current:find("-", 1, true) then return end
    if current ~= self.nameFrom then
        self.nameFrom, self.nameTo = current, WithoutServer(current, unit)
    end
    if self.nameTo ~= current then line:SetText(self.nameTo) end
end

-- Rewrites the guild line as "<Guild> Rank". Built from the unit's guild, not from the line's own text, so a rank
-- another addon appended (EllesmereUI's "Guild [Rank]") is replaced rather than repeated. The text is kept while
-- what it's made from stays the same, so redrawing a tooltip puts no new text together.
function T:FormatGuild(tip)
    local guild = self.guildName
    if not guild then return end
    local p, made = self.db.profile, self.guildText
    local color = p.highlightGuild and self.myGuild and p.ownGuildColor or p.guildColor
    local rank = p.guildRank and self.guildRank
    if rank == "" then rank = nil end
    local realm, rankColor = self.guildRealm, rank and p.rankColor
    if made.guild ~= guild or made.realm ~= realm or made.rank ~= rank or made.color ~= color or made.rankColor ~= rankColor then
        made.guild, made.realm, made.rank, made.color, made.rankColor = guild, realm, rank, color, rankColor
        made.text = GuildText(guild, realm, color, rank, rankColor)
    end
    local line, current = ns.FindTooltipLine(tip, guild)
    if line and current ~= made.text then line:SetText(made.text) end
end

-- Puts a player's class on the level line and their race on the line under it: "Level 21 Human (Player)" over
-- "Warlock" becomes "Level 21 Warlock" over "Human (Player)". Only when the game shows the class on a line of its own,
-- right under the one with the race. Where that line is (false for nowhere) is kept per unit, so a tooltip redrawn
-- several times a second reads at most those two lines; the texts are kept while the lines they're made from stay the
-- same.
local lineNames = {}
local function TooltipLine(tip, i)
    local names = lineNames[tip]
    if names == nil then
        local name = tip:GetName()
        names = name and { prefix = name .. "TextLeft" } or false
        lineNames[tip] = names
    end
    if not names then return nil end
    local name = names[i]
    if not name then name = names.prefix .. i; names[i] = name end
    local line = _G[name]
    local text = line and line:GetText()
    if IsSecret(text) then text = nil end
    return line, text
end

function T:SwapLevel(levelLine, level, classLine, class, race)
    local made = self.levelText
    if made.from ~= level or made.class ~= class or made.race ~= race then
        local first, last = level:find(race, 1, true)
        made.from, made.class, made.race = level, class, race
        made.level, made.under = level:sub(1, first - 1) .. class, race .. level:sub(last + 1)
    end
    levelLine:SetText(made.level)
    classLine:SetText(made.under)
end

function T:FormatLevel(tip)
    local race, class, guid = self.raceName, self.className, self.guid
    local index = guid and guid == self.classFor and self.classIndex
    if not race or index == false then return end
    -- A tooltip redrawn without the game rewriting its lines still shows the swap: its race line is ours.
    local made = self.levelText
    local swapped = made.class == class and made.race == race and made.under
    if index then
        local classLine, text = TooltipLine(tip, index)
        if text == class then
            local levelLine, level = TooltipLine(tip, index - 1)
            if level and level:find(race, 1, true) then return self:SwapLevel(levelLine, level, classLine, class, race) end
        elseif text and text == swapped then
            return
        end
    end
    -- Not read yet for this unit, or its lines moved: look through them all.
    local levelLine, level
    for i = 2, tip:NumLines() do
        local line, text = TooltipLine(tip, i)
        if text == class and levelLine then
            self.classFor, self.classIndex = guid, i
            return self:SwapLevel(levelLine, level, line, class, race)
        end
        if text and text == swapped then return end
        if text and text:find(race, 1, true) then levelLine, level = line, text else levelLine = nil end
    end
    -- Only kept for a unit the game names.
    if guid then self.classFor, self.classIndex = guid, false end
end

-- The faction logo in the tooltip's top right, under the text. Made when first shown.
function T:ShowLogo(faction)
    local logo = self.logo
    if not logo then
        logo = GameTooltip:CreateTexture(nil, "ARTWORK", nil, -8)
        logo:SetPoint("TOPRIGHT", GameTooltip, "TOPRIGHT", -6, -6)
        self.logo = logo
    end
    if logo.faction ~= faction then
        logo.faction, logo.aspect = faction, SetLogo(logo, faction)
        self:LayoutLogo()
    end
    if not self.logoShown then
        self.logoShown = true
        logo:Show()
    end
end

function T:HideLogo()
    if not self.logoShown then return end
    self.logoShown = false
    self.logo:Hide()
end

-- Sizes the logo as tall as chosen and as wide as its faction's emblem, at the chosen opacity.
function T:LayoutLogo()
    local logo, p = self.logo, self.db.profile
    if not logo then return end
    logo:SetSize(p.logoSize * (logo.aspect or 1), p.logoSize)
    logo:SetAlpha(p.logoAlpha)
    if p.factionStyle ~= "LOGO" then self:HideLogo() end
end

-- A faction's name in its color, with its logo after it, size pixels tall, when a size is given. The settings preview
-- draws it too.
local function FactionText(faction, name, color, size)
    local text = Hex(color) .. name .. "|r"
    if size then text = text .. " " .. LogoMarkup(faction, size) end
    return text
end

-- Shows the faction line ("Alliance", "Horde") as its faction's logo in the corner, taking the line out; or rewrites it
-- in its faction's color, with the same logo after it when chosen. Only a line that is the faction's name and nothing
-- else is, so a guild or name holding the word is left alone. The text is kept while what it's made from stays the same.
function T:FormatFaction(tip, style)
    local faction, name = self.faction, self.factionName
    if not faction then return end
    local line = ns.FindTooltipLine(tip, name, true)
    if not line then return end
    if style == "LOGO" then
        line:SetText("")
        line:Hide()
        return self:ShowLogo(faction)
    end
    local p, made = self.db.profile, self.factionText
    local color, icon = faction == "Alliance" and p.allianceColor or p.hordeColor, p.factionIcon
    -- The logo is as tall as the line's text, so a skin or a setting that changes the tooltip's font changes it.
    -- Asking the line is a call on the hottest path there is: it is only asked when something else about the line
    -- changed, or when no height has been read yet (Apply forgets it when the settings change).
    local size = made.size
    if made.name ~= name or made.color ~= color or made.icon ~= icon or (icon and not size) then
        if icon then
            local _, height = line:GetFont()
            size = floor((height or 12) + 0.5)
        else
            size = nil
        end
        made.name, made.color, made.icon, made.size = name, color, icon, size
        made.text = FactionText(faction, name, color, size)
    end
    line:SetText(made.text)
end

-- Public and officer guild notes by player name: "Name" for your realm, "Name-Realm" for any (on WoW Forever, the whole
-- name, spelled as ns.NameKey does). A big guild's roster takes long enough to read that doing it at once is felt as a
-- hitch, so it's read NOTES_CHUNK members a frame, and the notes read before stand until it's done. Roster updates only
-- mark it stale (they arrive often): a guildmate's tooltip has it read, at most every NOTES_EVERY seconds (notes rarely
-- change). The first tooltip gets its notes as the pass ends, if it still shows.
local CanSeeOfficerNotes = C_GuildInfo.CanViewOfficerNote or CanViewOfficerNote
function T:WantsNotes()
    local p = self.db.profile
    return p.guildNotes or p.officerNotes and (not CanSeeOfficerNotes or CanSeeOfficerNotes())
end

local reading -- the pass under way: notes and officer (what it has so far) and at, the next member
local function ReadSome()
    local pass = reading
    if not pass then return end
    -- In dungeons and raids, while chat is locked down, the game hides the roster from addons: the notes read before
    -- stay, and it's read again NOTES_EVERY seconds later.
    local members = T:IsEnabled() and IsInGuild() and GetNumGuildMembers()
    if IsSecret(members) or not members then
        reading, T.notesStale = nil, true
        return
    end
    local notes, officer, realm, regional = pass.notes, pass.officer, ns.RealmName(), ns.RegionalNames()
    local last = min(members, pass.at + T.NOTES_CHUNK - 1)
    for i = pass.at, last do
        local name, _, _, _, _, _, note, officerNote = GetGuildRosterInfo(i)
        if IsSecret(name) or IsSecret(note) or IsSecret(officerNote) then
            reading, T.notesStale = nil, true
            return
        end
        note, officerNote = note ~= "" and note or nil, officerNote ~= "" and officerNote or nil
        if name and (note or officerNote) then
            if regional then
                -- WoW Forever: by the whole name, spelled one way (ns.NameKey), as ReadUnit looks it up.
                local key = ns.NameKey(name)
                notes[key], officer[key] = note, officerNote
            else
                notes[name], officer[name] = note, officerNote
                local short, server = name:match("^(.-)%-(.+)$")
                if short and (not realm or server == realm) then notes[short], officer[short] = note, officerNote end
            end
        end
    end
    if last < members then
        pass.at = last + 1
        return C_Timer.After(0, ReadSome)
    end
    reading = nil
    -- A roster read in one go is done before the tooltip that asked adds its notes.
    local first = not T.notes and pass.at > 1
    T.notes, T.officerNotes = notes, officer
    if first and T.unit and GameTooltip:IsShown() then
        T:AddNotes(GameTooltip)
        GameTooltip:Show()
    end
end

-- Starts a pass, unless one is under way or the last was recent. A roster with nobody in it hasn't arrived yet (right
-- after login), and doesn't count as read.
function T:ReadNotes()
    local now = GetTime()
    if reading or not self.notesStale or now - self.notesRead < self.NOTES_EVERY then return end
    local members = GetNumGuildMembers()
    if not IsSecret(members) and (members or 0) == 0 then return end
    self.notesStale, self.notesRead = false, now
    reading = { notes = {}, officer = {}, at = 1 }
    ReadSome()
end

local function AddNote(tip, label, text)
    if text and text ~= "" then tip:AddDoubleLine(label, text, 0.6, 0.6, 0.6, 1, 1, 1) end
end

-- Adds a guildmate's public note and, when your rank can read it, officer note.
-- Whether the unit can be one of your guildmates is checked before the roster is read, so mobs and strangers never
-- trigger it; when the game can't say whether a player is in your guild, any player can be.
function T:AddNotes(tip)
    local p, key = self.db.profile, self.rosterName
    if not (key and self.isPlayer) or self.myGuild == false or not self:WantsNotes() or not IsInGuild() then return end
    self:ReadNotes()
    if not self.notes then return end
    if p.guildNotes then AddNote(tip, "Note", self.notes[key]) end
    if p.officerNotes then AddNote(tip, "Officer note", self.officerNotes[key]) end
end

-- GameTooltip filled in for a unit (see ns.HookUnitTooltip).
function T:OnUnitTooltip(tip, data, unit)
    if not self:IsEnabled() then return end
    unit = unit or self:MouseoverUnit(data)
    if not unit then return self:Clear() end
    local guid = UnitGUID(unit)
    if IsSecret(guid) then guid = nil end
    self:ReadUnit(unit, guid)
    -- What the bar shows depends only on the reading (see UpdateHealth), so a unit tooltip redrawn several times a
    -- second (unit frames refresh theirs) redraws nothing that didn't change.
    self.unit, self.guid = unit, guid
    if self.isPlayer ~= false and ns.RegionalNames() then self:FormatName(unit) end
    if self.db.profile.guildLine then self:FormatGuild(tip) end
    if self.db.profile.classFirst then self:FormatLevel(tip) end
    local style = self.db.profile.factionStyle
    if style ~= "NONE" then self:FormatFaction(tip, style) end
    self:AddNotes(tip)
    self:UpdateBorder()
    self:ShowBar(guid)
end

function T:Clear()
    -- Most clears are item and spell tooltips, with nothing of ours to undo.
    if not (self.bar and (self.unit or self.borderSaved)) then return end
    self.unit, self.guid = nil, nil
    self.bar:Hide()
    self:HideLogo()
    self:UpdateBorder()
end

-- Hooks are permanent, so each checks the module state. Registered a frame after login so they run
-- after other addons' login-time tooltip hooks and see their changes.
function T:HookTooltip()
    if self.hooked then return end
    self.hooked = true
    local tip = GameTooltip
    ns.HookUnitTooltip(self, function(tooltip, data, unit) self:OnUnitTooltip(tooltip, data, unit) end)
    if tip:HasScript("OnTooltipCleared") then tip:HookScript("OnTooltipCleared", function() self:Clear() end) end
    tip:HookScript("OnHide", function() self:Clear(); self:Watch(nil) end)
    -- Skins restyle the border when the tooltip shows, after the unit is set.
    tip:HookScript("OnShow", function() if self:IsEnabled() and self.unit then self:UpdateBorder() end end)
end

-- Roster updates only mark the guild notes stale (see ReadNotes), and what was read about the unit shown (its rank may
-- have changed, or your own guild). PLAYER_GUILD_UPDATE comes for other players too, as they come into view: only your
-- own guild changing drops the notes.
ns.Listen(T, { "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE" }, function(self, event, unit)
    self.readGuid = nil
    if event == "GUILD_ROSTER_UPDATE" then
        self.notesStale = true
    elseif not IsSecret(unit) and (not unit or unit == "player") then
        self.notesStale, self.notesRead, self.notes, reading = true, -math.huge, nil, nil
    end
end)

function T:OnListen()
    if not self.bar then self:CreateFrames() end
    -- Roster changes went unheard while it was off: notes and what was read about a unit are read afresh.
    self.notesStale, self.notesRead, self.readGuid = true, -math.huge, nil
    -- Notes come with the guild roster, which the game sends on request.
    if IsInGuild() then C_GuildInfo.GuildRoster() end
    if not self.hooked then C_Timer.After(0, function() self:HookTooltip() end) end
    self:Apply()
    HST.LSM.RegisterCallback(self, "LibSharedMedia_Registered", function(_, kind, name)
        local p = self.db.profile
        if (kind == "statusbar" and name == ns.BarTexture(p.texture)) or (kind == "font" and name == p.font) then self:Apply() end
    end)
end

function T:OnUnlisten()
    HST.LSM.UnregisterCallback(self, "LibSharedMedia_Registered")
    self:Clear()
    self:Watch(nil)
    self:UpdateScreenClamp()
    self:UpdateBlizzardBar()
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
function T:BuildOptions()
    local function apply() T:Apply() end
    local profile, option = ns.OptionsFor(T, apply)
    local function unset(key) return function() return not T.db.profile[key] end end
    local function media(kind, key, name, order)
        return ns.MediaOption(profile, kind, key, name, order, { disabled = unset("healthBar") }, apply)
    end
    local function notStyle(style) return function() return T.db.profile.factionStyle ~= style end end
    local section = ns.Section
    local noBar = unset("healthBar")
    return { name = "Better Tooltips", type = "group", args = {
        health = { type = "group", name = "Health bar", order = 1, args = {
            bar = section("Health bar", 1, {
                healthBar = option("toggle", "healthBar", "Show health bar", 1, {
                    desc = "Replaces the game's thin health bar under unit tooltips." }),
                barText = option("select", "barText", "Text", 2, { disabled = noBar,
                    values = { VALUE = "4215 / 5100", PERCENT = "83%", BOTH = "4215 / 5100 (83%)", NONE = "None" },
                    sorting = { "VALUE", "PERCENT", "BOTH", "NONE" } }),
                colorBy = option("select", "colorBy", "Color", 3, { disabled = noBar,
                    values = { CLASS = "Class & reaction", HEALTH = "By health", CUSTOM = "One color" },
                    sorting = { "CLASS", "HEALTH", "CUSTOM" },
                    desc = "Class & reaction: players by class, NPCs by reaction (red hostile, yellow neutral, green friendly, "
                        .. "grey when tapped by others). By health: green when full, yellow at half and red when low, also "
                        .. "in combat and dungeons." }),
                healthColor = option("color", "healthColor", "Bar color", 4, {
                    hidden = function() return T.db.profile.colorBy ~= "CUSTOM" end, disabled = noBar }),
            }),
            size = section("Size", 2, {
                barHeight = option("range", "barHeight", "Height", 1, { min = 2, max = 30, step = 1 }),
                barGap = option("range", "barGap", "Gap", 2, { min = 0, max = 10, step = 1 }),
            }, { disabled = noBar }),
            style = section("Style", 3, {
                texture = media("statusbar", "texture", "Texture", 1),
                font = media("font", "font", "Font", 2),
                fontSize = option("range", "fontSize", "Text size", 3, { min = 6, max = 24, step = 1 }),
                outline = option("select", "outline", "Outline", 4, ns.With({
                    desc = ns.OutlineDesc() }, ns.OutlineChoices())),
                backgroundColor = option("color", "backgroundColor", "Background", 5),
                barBorderColor = option("color", "barBorderColor", "Border", 6),
                barBorderSize = option("range", "barBorderSize", "Border size", 7, { min = 0, max = 4, step = 1,
                    desc = "In pixels. 0 hides it." }),
            }, { disabled = noBar }),
        } },
        lines = { type = "group", name = "Text", order = 5, args = {
            text = section("Settings", 1, {
                classFirst = option("toggle", "classFirst", "Class After Level", 1),
            }),
        } },
        border = { type = "group", name = "Border", order = 2, args = {
            border = section("Border", 1, {
                classBorder = option("toggle", "classBorder", "Class-colored border", 1, {
                    desc = "Colors players' tooltip borders by class. Also works on tooltips restyled by other addons." }),
                reactionBorder = option("toggle", "reactionBorder", "NPC Reaction Color", 2, { disabled = unset("classBorder"),
                    desc = "Colors NPC tooltip borders by reaction: red hostile, yellow neutral, green friendly, grey when tapped by others." }),
                borderSize = option("range", "borderSize", "Thickness", 3, { min = 1, max = 4, step = 1, disabled = unset("classBorder"),
                    desc = "Only for tooltips restyled by another addon." }),
            }),
        } },
        guild = { type = "group", name = "Guild", order = 3, args = {
            guild = section("Guild line", 1, {
                guildLine = option("toggle", "guildLine", "Show as <Guild> Rank", 1, {
                    desc = "Rewrites the guild line under a player's name, replacing any rank another addon added." }),
                guildRank = option("toggle", "guildRank", "Show rank", 2, { disabled = unset("guildLine") }),
                guildColor = option("color", "guildColor", "Guild color", 3, { disabled = unset("guildLine") }),
                rankColor = option("color", "rankColor", "Rank color", 4,
                    { disabled = function() return not (T.db.profile.guildLine and T.db.profile.guildRank) end }),
                highlightGuild = option("toggle", "highlightGuild", "Highlight Own Guild", 5, { disabled = unset("guildLine") }),
                ownGuildColor = option("color", "ownGuildColor", "Own Guild Color", 6,
                    { disabled = function() return not (T.db.profile.guildLine and T.db.profile.highlightGuild) end }),
            }),
            notes = section("Guild notes", 2, {
                guildNotes = option("toggle", "guildNotes", "Show public note", 1),
                officerNotes = option("toggle", "officerNotes", "Show officer note", 2,
                    { desc = "Only if your guild rank can read officer notes." }),
            }),
        } },
        faction = { type = "group", name = "Faction", order = 4, args = {
            faction = section("Faction", 1, {
                factionStyle = option("select", "factionStyle", "Faction Style", 1, {
                    values = { LOGO = "Logo in the corner", LINE = "Colored line", NONE = "The game's line" },
                    sorting = { "LOGO", "LINE", "NONE" },
                    desc = "Logo in the corner: the Alliance or Horde line becomes a see-through emblem in the tooltip's "
                        .. "top right. Colored line: the line in its faction's color." }),
            }),
            logo = section("Logo", 2, {
                logoAlpha = option("range", "logoAlpha", "Opacity", 1, { min = 0.05, max = 1, step = 0.05, isPercent = true }),
                logoSize = option("range", "logoSize", "Size", 2, { min = 12, max = 64, step = 1 }),
            }, { hidden = notStyle("LOGO") }),
            line = section("Line", 3, {
                factionIcon = option("toggle", "factionIcon", "Show faction logo", 1),
                allianceColor = option("color", "allianceColor", "Alliance color", 2),
                hordeColor = option("color", "hordeColor", "Horde color", 3),
            }, { hidden = notStyle("LINE") }),
        } },
    } }
end

---------------------------------------------------------------------------
-- Settings preview: a sample player tooltip drawn with the active profile's settings. The player is your guildmate,
-- of your faction until a faction's color is changed, then of that faction.
---------------------------------------------------------------------------
local ROW, INSET = 14, 8 -- the sample's line pitch and how far its text is inset
local GREY = "|cff999999" -- the labels of two-column lines (see AddNote)
local RACES = { Alliance = "Gnome", Horde = "Undead" }
local FACTION_NAMES = { Alliance = FACTION_ALLIANCE, Horde = FACTION_HORDE }
local function Mage() return RAID_CLASS_COLORS.MAGE end

-- The sample's lines, in the order the game shows them. Each gives its text for the profile and the sample (and the
-- right-hand text of a two-column line), or nothing when it doesn't show. The extras and Recent Allies add theirs.
local previewLines = {}
function T:PreviewLine(order, text)
    previewLines[#previewLines + 1] = { order = order, text = text }
    table.sort(previewLines, function(a, b) return a.order < b.order end)
end
T:PreviewLine(1, function() return Hex(Mage()) .. "Haste Forever|r" end)
T:PreviewLine(2, function(p)
    if not p.guildLine then return "Exertion" end
    return GuildText("Exertion", nil, p.highlightGuild and p.ownGuildColor or p.guildColor, p.guildRank and "Guild Master" or nil, p.rankColor)
end)
T:PreviewLine(3, function(p, v)
    if p.classFirst then return "Level 60 Mage" end
    return "Level 60 " .. RACES[v.faction] .. " (Player)"
end)
T:PreviewLine(3.5, function(p, v)
    if p.classFirst then return RACES[v.faction] .. " (Player)" end
    return "Mage"
end)
T:PreviewLine(4, function(p, v)
    local style, name = p.factionStyle, FACTION_NAMES[v.faction]
    if style == "LOGO" then return nil end
    if style == "NONE" then return name end
    return FactionText(v.faction, name, v.faction == "Alliance" and p.allianceColor or p.hordeColor, p.factionIcon and v.lineSize or nil)
end)
T:PreviewLine(5, function(p) if p.guildNotes then return GREY .. "Note|r", "Main tank" end end)
T:PreviewLine(6, function(p) if p.officerNotes then return GREY .. "Officer note|r", "Alt of Swiftblade" end end)

-- The sample's nth line (its left-hand text), made when first needed.
local function Line(v, n)
    local line = v.left[n]
    if not line then
        line = ns.Widgets.Text(v.box, n == 1 and "GameFontNormal" or "GameFontHighlightSmall")
        line:SetPoint("TOPLEFT", INSET, -7 - (n - 1) * ROW)
        v.left[n] = line
    end
    return line
end

-- Sets a line's text and shows it; returns its width. What didn't change since the last draw isn't set again.
local function SetLine(line, text)
    if line.hstText ~= text then
        line.hstText = text
        line:SetText(text)
        line.hstWidth = line:GetStringWidth()
    end
    if not line.hstShown then
        line.hstShown = true
        line:Show()
    end
    return line.hstWidth
end
local function HideLine(line)
    if line and line.hstShown ~= false then
        line.hstShown = false
        line:Hide()
    end
end

-- Shows the sample's lines; returns how many and the widest's width.
local function DrawLines(v, p)
    local rows, width = 0, 0
    for i = 1, #previewLines do
        local text, right = previewLines[i].text(p, v)
        if text then
            rows = rows + 1
            local lineWidth = SetLine(Line(v, rows), text)
            local other = v.right[rows]
            if right then
                if not other then
                    other = ns.Widgets.Text(v.box, "GameFontHighlightSmall", nil, "RIGHT")
                    other:SetPoint("TOPRIGHT", -INSET, -7 - (rows - 1) * ROW)
                    v.right[rows] = other
                end
                lineWidth = lineWidth + 12 + SetLine(other, right)
            else
                HideLine(other)
            end
            width = max(width, lineWidth)
        end
    end
    for i = rows + 1, #v.left do
        HideLine(v.left[i])
        HideLine(v.right[i])
    end
    return rows, width
end

function T:DrawPreview(frame)
    local W, p = ns.Widgets, self.db.profile
    local v = frame.hstTip
    if not v then
        v = { left = {}, right = {} }
        frame.hstTip = v
        v.box = CreateFrame("Frame", nil, frame)
        W.Fill(v.box, { 0.02, 0.02, 0.02, 0.95 }):SetAllPoints()
        v.edges = CreateEdges(v.box)
        v.logo = v.box:CreateTexture(nil, "ARTWORK", nil, -8)
        v.logo:SetPoint("TOPRIGHT", -4, -4)
        v.bar = CreateFrame("StatusBar", nil, v.box)
        v.bar:SetMinMaxValues(0, 1)
        v.bar:SetValue(0.83)
        v.bar.background = W.Fill(v.bar, { 0, 0, 0, 1 })
        v.bar.background:SetAllPoints()
        v.bar.edges = CreateEdges(v.bar)
        v.bar.text = v.bar:CreateFontString(nil, "OVERLAY")
        v.bar.text:SetPoint("CENTER")
        v.bar.text:SetShadowColor(0, 0, 0, 0.9)
        v.bar.text:SetShadowOffset(1, -1)
        -- A logo in a line is as tall as its text (see FormatFaction).
        local _, size = Line(v, 2):GetFont()
        v.lineSize = floor((size or 10) + 0.5)
        local faction = UnitFactionGroup("player")
        v.faction = not IsSecret(faction) and FACTIONS[faction] and faction or "Alliance"
        v.allianceColor, v.hordeColor = p.allianceColor, p.hordeColor
    end
    -- A faction's color changed (a new table each time): the sample turns to that faction. A profile switch changes
    -- both, and keeps it.
    local alliance, horde = p.allianceColor ~= v.allianceColor, p.hordeColor ~= v.hordeColor
    if alliance ~= horde then v.faction = alliance and "Alliance" or "Horde" end
    v.allianceColor, v.hordeColor = p.allianceColor, p.hordeColor

    local rows, width = DrawLines(v, p)
    local boxWidth, boxHeight = max(150, floor(width + 2 * INSET + 1)), 10 + rows * ROW
    if v.width ~= boxWidth or v.height ~= boxHeight then
        v.width, v.height = boxWidth, boxHeight
        v.box:SetSize(boxWidth, boxHeight)
    end
    local logo = p.factionStyle == "LOGO"
    if logo and v.logoFaction ~= v.faction then
        v.logoFaction = v.faction
        v.logoAspect = SetLogo(v.logo, v.faction)
    end
    if logo then
        v.logo:SetSize(p.logoSize * v.logoAspect, p.logoSize)
        v.logo:SetAlpha(p.logoAlpha)
    end
    v.logo:SetShown(logo)

    -- The tooltip, its bar and a logo taller than it, scaled down together when they wouldn't fit the stage, and
    -- centered on it.
    local height = boxHeight + (p.healthBar and (p.barGap + p.barHeight + 2 * p.barBorderSize) or 0)
    if logo then height = max(height, 4 + p.logoSize) end
    local stageWidth, stageHeight = W.PREVIEW_WIDTH, W.PREVIEW_HEIGHT
    local scale = min(1, (stageHeight - 12) / height, (stageWidth - 12) / boxWidth)
    local top = (stageHeight - height * scale) / 2
    if v.scale ~= scale or v.top ~= top then
        v.scale, v.top = scale, top
        v.box:SetScale(scale)
        v.box:ClearAllPoints()
        v.box:SetPoint("TOP", frame, "TOP", 0, -top / scale)
    end

    -- The border as drawn over tooltips other addons restyle (see UpdateBorder). Sizes here are in the stage's units.
    local class = Mage()
    if p.classBorder then
        v.edges:Layout(v.box, p.borderSize, false)
        v.edges:SetColor(class.r, class.g, class.b, 1)
    else
        v.edges:Layout(v.box, 1, false)
        v.edges:SetColor(0.35, 0.35, 0.35, 1)
    end
    v.edges:SetShown(true)

    local bar = v.bar
    bar:SetShown(p.healthBar)
    if not p.healthBar then return end
    local edge = Border(bar, p.barBorderSize) -- as thick as the border is drawn
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", v.box, "BOTTOMLEFT", edge, -(p.barGap + edge))
    bar:SetPoint("TOPRIGHT", v.box, "BOTTOMRIGHT", -edge, -(p.barGap + edge))
    bar:SetHeight(p.barHeight)
    bar:SetStatusBarTexture(ns.Media("statusbar", p.texture))
    if p.colorBy == "CLASS" then
        bar:SetStatusBarColor(class.r, class.g, class.b, 1)
    elseif p.colorBy == "HEALTH" then
        bar:SetStatusBarColor(HealthColor(0.83))
    else
        bar:SetStatusBarColor(unpack(p.healthColor))
    end
    bar.background:SetColorTexture(unpack(p.backgroundColor))
    bar.edges:Layout(bar, p.barBorderSize, true)
    bar.edges:SetColor(unpack(p.barBorderColor))
    bar.edges:SetShown(edge > 0)
    ns.SetFont(bar.text, ns.Media("font", p.font), p.fontSize, ns.OutlineFlags(p.outline))
    bar.text:SetText(p.barText == "PERCENT" and "83%" or p.barText == "BOTH" and "4215 / 5100 (83%)" or p.barText == "NONE" and "" or "4215 / 5100")
end
