-- XP Tracker settings and previews, described as an options tree that Settings/Panel.lua renders. ns.TrackerOptions
-- builds them for any tracker bar (see ns.TrackerBar); Rep Tracker's are in RepTrackerOptions.lua.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local X = ns.XPTracker
local min, max, floor = math.min, math.max, math.floor

-- Select choices as { key, label, key, label, ... }; returns the values table and display order.
local function choices(list)
    local result, order = {}, {}
    for i = 1, #list, 2 do result[list[i]] = list[i + 1]; order[#order + 1] = list[i] end
    return result, order
end

-- The settings pages of tracker M, from its spec (see ns.TrackerOptions).
local function BuildOptions(M, spec)
    local with, section = ns.With, ns.Section
    -- Built here, with the settings page: most sessions never open it.
    local anchors, anchorOrder = choices({ "TOPLEFT", "Top left", "TOP", "Top", "TOPRIGHT", "Top right",
        "LEFT", "Left", "CENTER", "Center", "RIGHT", "Right",
        "BOTTOMLEFT", "Bottom left", "BOTTOM", "Bottom", "BOTTOMRIGHT", "Bottom right" })
    local aligns, alignOrder = choices({ "LEFT", "Left", "CENTER", "Center", "RIGHT", "Right" })
    local stratas, strataOrder = choices({ "BACKGROUND", "Background", "LOW", "Low", "MEDIUM", "Medium", "HIGH", "High", "DIALOG", "Dialog" })
    local OUTLINES = { "", "None", "OUTLINE", "Outline", "THICKOUTLINE", "Thick outline",
        "MONOCHROME", "Monochrome", "MONOCHROME,OUTLINE", "Monochrome outline" }
    local outlines, outlineOrder = choices(OUTLINES)
    local labelOutlines, labelOutlineOrder = choices({ "INHERIT", "Global outline", unpack(OUTLINES) })
    if ns.AddOnLoaded("EllesmereUI") then
        outlines.EUI, labelOutlines.EUI = "Match EllesmereUI", "Match EllesmereUI"
        table.insert(outlineOrder, 1, "EUI")
        table.insert(labelOutlineOrder, 2, "EUI")
    end
    local function apply() M:Apply() end
    -- Settings of a text label (textKey) live in its own table; the rest in the profile.
    local function target(textKey)
        if textKey then return function() return M.db.profile.texts[textKey] end end
        return function() return M.db.profile end
    end
    local function option(kind, key, name, order, extra, textKey)
        return ns.Option(target(textKey), kind, key, name, order, extra, apply)
    end
    local function range(key, name, order, low, high, step, textKey)
        return option("range", key, name, order, { min = low, max = high, step = step or 1 }, textKey)
    end
    local function toggle(key, name, order, desc, textKey)
        return option("toggle", key, name, order, { desc = desc }, textKey)
    end
    -- Horizontal (axis 1) or vertical (axis 2) position, in the active Edit Mode layout when kept per layout.
    local function position(axis, name, order, low, high)
        return { type = "range", name = name, order = order, min = low, max = high, step = 1,
            get = function() return (select(axis, M:GetPosition())) end,
            set = function(_, value)
                local x, y = M:GetPosition()
                if axis == 1 then x = value else y = value end
                M:SetPosition(x, y); M:Apply()
            end }
    end
    local function color(key, name, order, textKey)
        return option("color", key, name, order, nil, textKey)
    end
    local function dropdown(key, name, order, list, sorting, textKey)
        return option("select", key, name, order, { values = list, sorting = sorting }, textKey)
    end
    local function media(kind, key, name, order, pathKey, textKey)
        local settings = target(textKey)
        -- A custom file path replaces the menu choice; a label's blank choice uses the global font.
        return ns.MediaOption(settings, kind, key, name, order, { disabled = function() return settings()[pathKey] ~= "" end },
            apply, textKey and "Global font")
    end
    local function path(key, name, order, textKey)
        return option("input", key, name, order, { width = "full",
            desc = "A file in the WoW folder, such as Interface\\AddOns\\MyMedia\\MyFile.ttf or .tga. Used instead of "
                .. "the menu. New files need a game restart." }, textKey)
    end
    -- Predicates for `disabled`.
    local function whenSet(key) return function() return M.db.profile[key] end end
    local function whenUnset(key) return function() return not M.db.profile[key] end end

    local unit = spec.unit
    local options = { name = M.info.name, type = "group", args = {} }
    options.args.general = { type = "group", name = "General", order = 1, args = {
        bar = section("Tracker", 1, {
            preview = { type = "toggle", name = "Preview", order = 1, desc = spec.previewDesc,
                get = function() return M.preview end, set = function(_, v) M.preview = v; M:Render() end },
            hideBlizzard = toggle("hideBlizzard", spec.hideGame, 2),
        }),
        mouse = section("Mouse", 2, {
            locked = toggle("locked", "Lock position", 1, "Unlock to drag the bar."),
            clickThrough = option("toggle", "clickThrough", "Click-through", 2, {
                desc = "While locked, the bar ignores the mouse: clicks and camera drags reach the world behind it, and it "
                    .. "shows no tooltip or " .. spec.click .. ". Not available with Mouseover only.",
                disabled = whenSet("mouseover") }),
            tooltip = toggle("tooltip", "Tooltip", 3, spec.tooltipDesc),
            ignoreMouseInCombat = toggle("ignoreMouseInCombat", "Ignore mouse in combat", 4,
                "In combat, the bar shows no tooltip, stays faded with Mouseover only, and lets clicks pass through."),
        }),
    } }
    options.args.visibility = { type = "group", name = "Visibility", order = 2, args = {
        status = { type = "description", order = 0, fontSize = "medium", name = function()
            if M.preview then return "Status: |cffffd100preview on, rules ignored|r" end
            local reason = M:HiddenReason()
            return "Status: " .. (reason and spec.hidden[reason] or "shown")
        end },
        hide = section("Hide", 1, {
            hideMax = toggle("hideMax", spec.hideMax[1], 1, spec.hideMax[2]),
            hideDungeon = toggle("hideDungeon", "In dungeons", 2, "Battlegrounds and arenas don't count."),
            hideRaid = toggle("hideRaid", "In raids", 3, "Only inside raid instances, not in a raid group elsewhere."),
            hideCombat = toggle("hideCombat", "In combat", 4),
        }),
        fade = section("Opacity", 2, {
            alpha = range("alpha", "Opacity", 1, 0.05, 1, 0.01),
            combatAlpha = with(range("combatAlpha", "Combat opacity", 2, 0, 1, 0.01), {
                disabled = whenSet("hideCombat") }),
            mouseover = toggle("mouseover", "Mouseover only", 3,
                "While locked, the bar shows only when you point at it."),
        }),
    } }
    options.args.layout = { type = "group", name = "Size & position", order = 3, args = {
        size = section("Size", 1, {
            width = range("width", "Width", 1, 20, 2400), height = range("height", "Height", 2, 6, 600),
            scale = with(range("scale", "Scale", 3, 0.25, 3, 0.01), {
                desc = "Other than 100% can blur the bar. Width, Height and Text size keep it sharp." }),
        }),
        position = section("Position", 2, {
            x = position(1, "Horizontal", 1, -4000, 4000), y = position(2, "Vertical", 2, -2400, 2400),
            strata = with(dropdown("strata", "Layer", 3, stratas, strataOrder), { desc = "Raise this if other frames cover the bar." }),
            center = { type = "execute", name = "Center", order = 4,
                func = function() M:SetPosition(0, 0); M:Apply() end },
            perLayout = toggle("perLayout", "Per-Layout Position", 5,
                "Saves a separate bar position for each Edit Mode layout."),
            forgetLayouts = { type = "execute", name = "Reset Layout Positions", order = 6, confirm = true,
                desc = "Clears saved Edit Mode layout positions so every layout uses the shared position.",
                confirmText = "Forget the bar's position in every Edit Mode layout? Each layout goes back to the shared position.",
                disabled = function() return next(M.db.profile.layouts) == nil end,
                func = function() wipe(M.db.profile.layouts); M:Apply() end },
        }),
        fill = section("Fill", 3, {
            orientation = dropdown("orientation", "Orientation", 1, { HORIZONTAL = "Horizontal", VERTICAL = "Vertical" }, { "HORIZONTAL", "VERTICAL" }),
            reverse = toggle("reverse", "Reverse fill", 2, "Fills from right to left, or top to bottom when vertical."),
        }),
    } }
    options.args.style = { type = "group", name = "Bar", order = 4, args = {
        textures = section("Textures", 1, {
            texture = media("statusbar", "texture", "Bar", 1, "texturePath"),
            backgroundTexture = media("statusbar", "backgroundTexture", "Background", 2, "backgroundPath"),
            texturePath = path("texturePath", "Custom bar texture", 3),
            backgroundPath = path("backgroundPath", "Custom BG Texture", 4),
        }),
        colors = section("Colors", 2, {
            backgroundColor = color("backgroundColor", "Background", 3),
        }),
        border = section("Border", 4, {
            border = range("border", "Border size", 1, 0, 12),
            borderColor = with(color("borderColor", "Border color", 2), { disabled = function() return M.db.profile.border == 0 end }),
            padding = with(range("padding", "Padding", 3, 0, 20), { desc = "Space between the border and the fill." }),
        }),
        details = section("Divisions & spark", 5, {
            ticks = with(range("ticks", "Divisions", 1, 0, 40), { desc = "Splits the bar into this many parts. 0 or 1: none." }),
            tickColor = with(color("tickColor", "Division color", 2), { disabled = function() return M.db.profile.ticks < 2 end }),
            spark = toggle("spark", "Spark", 3, spec.sparkDesc),
            sparkWidth = with(range("sparkWidth", "Spark width", 4, 1, 8), { disabled = whenUnset("spark") }),
            sparkColor = with(color("sparkColor", "Spark color", 5), { disabled = whenUnset("spark") }),
        }),
    } }
    options.args.fonts = { type = "group", name = "Text", order = 5, args = {
        font = section("Font", 1, {
            font = with(media("font", "font", "Font", 1, "fontPath"), { desc = "Used by every label without its own font." }),
            outline = with(dropdown("outline", "Outline", 2, outlines, outlineOrder), {
                desc = ns.OutlineDesc(true) }),
            textScale = with(range("textScale", "Text size", 3, 0.5, 3, 0.05), { isPercent = true,
                desc = "Resizes every label." }),
            fontPath = path("fontPath", "Custom font", 4),
        }),
        numbers = section("Numbers", 2, {
            compact = toggle("compact", "Short numbers", 1, "12.3k and 1.2m instead of full numbers."),
            decimals = range("decimals", "Percent decimals", 2, 0, 2),
            numberClassColor = toggle("numberClassColor", "Class-Colored Numbers", 3),
            numberColor = with(color("numberColor", "Number color", 4), { disabled = whenSet("numberClassColor") }),
        }),
    } }
    options.args.texts = { type = "group", name = "Text labels", order = 6, args = {
        help = { type = "description", order = 0, name = "Each label has its own text, font and position.\n\n" .. spec.tokens },
    } }
    for index, label in ipairs(spec.labels) do
        local key = label[1]
        local function hidden() return not M.db.profile.texts[key].enabled end
        options.args.texts.args[key] = { type = "group", name = label[2], order = index, args = {
            enabled = toggle("enabled", "Show", 1, nil, key),
            reset = { type = "execute", name = "Reset label", order = 2, confirm = true,
                confirmText = "Restore this label's default text, font and position?",
                func = function() M.db.profile.texts[key] = CopyTable(M.defaults.profile.texts[key]); M:Apply() end },
            template = option("input", "template", "Text", 3, { width = "full", desc = spec.tokens, disabled = hidden }, key),
            font = section("Font", 4, {
                -- An option's own disabled replaces its group's, so repeat the label check here.
                font = with(media("font", "font", "Font", 1, "fontPath", key),
                    { disabled = function() return hidden() or M.db.profile.texts[key].fontPath ~= "" end }),
                size = with(range("size", "Size", 2, 6, 64, 1, key), { desc = "Scaled by Text size on the Text page." }),
                outline = dropdown("outline", "Outline", 3, labelOutlines, labelOutlineOrder, key),
                color = color("color", "Color", 4, key),
                colorNumbers = toggle("colorNumbers", "Color numbers", 5, "Uses the colors on the Text page.", key),
                shadow = toggle("shadow", "Shadow", 6, nil, key),
                fontPath = path("fontPath", "Custom font", 7, key),
            }, { disabled = hidden }),
            position = section("Position", 5, {
                point = with(dropdown("point", "Anchor", 1, anchors, anchorOrder, key), { desc = "Point on the bar the label attaches to." }),
                align = dropdown("align", "Alignment", 2, aligns, alignOrder, key),
                width = with(range("width", "Width", 3, 0, 2400, 1, key), { desc = "0 fits the text." }),
                x = range("x", "Horizontal offset", 4, -2000, 2000, 1, key),
                y = range("y", "Vertical offset", 5, -1000, 1000, 1, key),
            }, { disabled = hidden }),
        } }
    end
    options.args.stats = { type = "group", name = "Session", order = 7, args = {
        session = section("Session", 1, {
            resetOnLogin = toggle("resetOnLogin", "Reset on Login", 1, "Starts a new session each time you log in."),
            resetOnReload = toggle("resetOnReload", "Reset on /reload", 2, "Starts a new session on UI reload."),
            pauseAFK = toggle("pauseAFK", "Pause When AFK", 3, "AFK time doesn't count toward " .. unit .. " per hour."),
            updateInterval = with(range("updateInterval", "Refresh Rate (sec)", 4, 1, 10), {
                desc = "How often " .. unit .. " per hour and the times update." }),
            resetStats = { type = "execute", name = "Reset session", order = 5, confirm = true,
                confirmText = "Reset this character's session " .. unit .. " and time?", func = function() M:ResetSession() end },
        }),
    } }
    spec.extend({ option = option, toggle = toggle, color = color, with = with, section = section,
        whenSet = whenSet, whenUnset = whenUnset }, options)
    return options
end

-- The tweak list's small sample of tracker M's bar with the active profile's colors and textures.
local function DrawPreview(M, spec, frame)
    local fills = spec.previewFills
    local v = frame[spec.previewKey]
    if not v then
        v = { fills = {}, ticks = {} }
        frame[spec.previewKey] = v
        v.bar = CreateFrame("Frame", nil, frame)
        v.bar:SetPoint("CENTER", 0, 4)
        v.background = v.bar:CreateTexture(nil, "BACKGROUND")
        v.background:SetAllPoints()
        v.border = ns.CreateEdges(v.bar, "BORDER")
        -- Wider fills lie under narrower ones, so they show in the bar's order.
        for i in ipairs(fills) do v.fills[i] = v.bar:CreateTexture(nil, "ARTWORK", nil, i) end
        v.spark = v.bar:CreateTexture(nil, "OVERLAY", nil, 1)
        v.spark:SetTexture(ns.WHITE)
        v.left = v.bar:CreateFontString(nil, "OVERLAY")
        v.percent = v.bar:CreateFontString(nil, "OVERLAY")
        v.labels = { v.left, v.percent }
    end
    local p = M.db.profile
    -- Laid along the bar's orientation and fill direction: a vertical bar stands in the card, its labels beside it.
    local horizontal = p.orientation == "HORIZONTAL"
    -- The preview box may not be laid out yet on the frame it is created (width 0).
    local available = frame:GetWidth()
    local length = horizontal and min((available and available > 100 and available or 256) - 32, 200) or 96
    local thickness = max(8, min(horizontal and p.height or p.width, 22))
    -- In whole screen pixels, as on the bar.
    local inset = min(ns.Pixels(v.bar, p.padding) + ns.Border(v.bar, p.border), thickness / 2 - 1)
    local thin = ns.Pixels(v.bar, 1)
    local width, height = horizontal and length or thickness, horizontal and thickness or length
    v.bar:SetSize(width, height)
    v.border:Layout(v.bar, p.border, false)
    v.border:SetColor(unpack(p.borderColor))
    v.border:SetShown(p.border > 0)
    v.background:SetTexture(ns.Media("statusbar", p.backgroundTexture, p.backgroundPath))
    v.background:SetVertexColor(unpack(p.backgroundColor))
    local inner, across = length - inset * 2, thickness - inset * 2
    -- The side the bar fills from, and the corners of that side.
    local first, second
    if horizontal then first, second = p.reverse and "TOPRIGHT" or "TOPLEFT", p.reverse and "BOTTOMRIGHT" or "BOTTOMLEFT"
    else first, second = p.reverse and "TOPLEFT" or "BOTTOMLEFT", p.reverse and "TOPRIGHT" or "BOTTOMRIGHT" end
    local step = p.reverse and -1 or 1
    for i, entry in ipairs(fills) do
        local fill, fraction = v.fills[i], entry[2]
        fill:SetTexture(ns.Media("statusbar", p.texture, p.texturePath))
        fill:SetVertexColor(unpack(M:BarColor(entry[1])))
        fill:ClearAllPoints()
        if horizontal then
            fill:SetPoint(first, inset * step, -inset)
            fill:SetPoint(second, inset * step, inset)
            fill:SetWidth(inner * fraction)
        else
            fill:SetPoint(first, inset, inset * step)
            fill:SetPoint(second, -inset, inset * step)
            fill:SetHeight(inner * fraction)
        end
        fill:SetShown(not entry[3] or p[entry[3]])
    end
    -- The spark at the main fill's end.
    local main = fills[#fills][2]
    v.spark:SetShown(p.spark)
    if p.spark then
        local edge = inset + inner * main
        if p.reverse then edge = length - edge end
        v.spark:SetVertexColor(unpack(p.sparkColor))
        v.spark:ClearAllPoints()
        if horizontal then
            v.spark:SetSize(p.sparkWidth, across)
            v.spark:SetPoint("CENTER", v.bar, "BOTTOMLEFT", edge, thickness / 2)
        else
            v.spark:SetSize(across, p.sparkWidth)
            v.spark:SetPoint("CENTER", v.bar, "BOTTOMLEFT", thickness / 2, edge)
        end
    end
    for i = 1, 39 do
        local tick = v.ticks[i]
        if i < p.ticks then
            if not tick then tick = v.bar:CreateTexture(nil, "OVERLAY"); v.ticks[i] = tick end
            tick:SetColorTexture(unpack(p.tickColor))
            tick:ClearAllPoints()
            if horizontal then
                tick:SetSize(thin, across)
                tick:SetPoint("BOTTOMLEFT", inset + inner * i / p.ticks, inset)
            else
                tick:SetSize(across, thin)
                tick:SetPoint("BOTTOMLEFT", inset, inset + inner * i / p.ticks)
            end
            tick:Show()
        elseif tick then tick:Hide() end
    end
    local font = ns.Media("font", p.font, p.fontPath)
    for _, fs in ipairs(v.labels) do
        ns.SetFont(fs, font, 11, ns.OutlineFlags(p.outline))
        fs:SetTextColor(0.93, 0.95, 1)
        fs:ClearAllPoints()
    end
    if horizontal then
        v.left:SetPoint("LEFT", 6, 0)
        v.percent:SetPoint("RIGHT", -6, 0)
    else
        v.left:SetPoint("BOTTOMLEFT", v.bar, "TOPRIGHT", 6, -12)
        v.percent:SetPoint("TOPLEFT", v.bar, "BOTTOMRIGHT", 6, 12)
    end
    v.left:SetText(spec.previewText)
    v.percent:SetText(string.format("%." .. p.decimals .. "f%%", main * 100))
end

-- Where a point sits along a side: 0 at the left or bottom, 1 at the right or top.
local function Along(point, low, high)
    if point:find(low, 1, true) then return 0 end
    if point:find(high, 1, true) then return 1 end
    return 0.5
end

-- What the Visibility page's opacity settings do, for the note under the preview; nil when the bar always shows at
-- its opacity. Hiding at maximum level, in dungeons and in raids depends on where you are, and the page says so.
local function PreviewVisibility(p)
    local hover = p.mouseover and (p.locked and "Hidden until you point at it" or "Mouseover only starts once it's locked")
    local combat
    if p.hideCombat or p.combatAlpha == 0 then combat = "Hidden in combat"
    elseif p.mouseover and p.locked and p.ignoreMouseInCombat then combat = "Stays hidden in combat"
    elseif p.combatAlpha ~= p.alpha then combat = ("In combat: %d%%"):format(floor(p.combatAlpha * 100 + 0.5)) end
    if hover and combat then return hover .. ". " .. combat end
    return hover or combat
end

-- Live preview in the settings window: the whole bar at its own size and scale (smaller only to fit), every shown label
-- reading sample numbers, as the settings make it. On a label's own page, that label is marked.
local function DrawLivePreview(M, spec, frame, width, height, path)
    local p = M.db.profile
    local v = frame.hstLive
    if not v then
        v = { fills = {}, ticks = {}, labels = {} }
        frame.hstLive = v
        v.box = CreateFrame("Frame", nil, frame)
        v.background = v.box:CreateTexture(nil, "BACKGROUND")
        v.background:SetAllPoints()
        v.border = ns.CreateEdges(v.box, "BORDER")
        v.overlay = CreateFrame("Frame", nil, v.box)
        v.overlay:SetAllPoints()
        v.overlay:SetFrameLevel(v.box:GetFrameLevel() + 2)
        v.spark = v.overlay:CreateTexture(nil, "ARTWORK")
        v.spark:SetTexture(ns.WHITE)
        for key in pairs(M.defaults.profile.texts) do v.labels[key] = v.overlay:CreateFontString(nil, "OVERLAY") end
        -- The marked label: a faint box around it.
        local W = ns.Widgets
        v.focus = CreateFrame("Frame", nil, v.overlay)
        W.Fill(v.focus, W.C.accentWash):SetAllPoints()
        W.Border(v.focus, W.C.accent)
    end
    local bw, bh = p.width, p.height
    v.box:SetSize(bw, bh)
    v.box:SetAlpha(p.alpha)
    v.border:Layout(v.box, p.border, false)
    v.border:SetColor(unpack(p.borderColor))
    v.border:SetShown(p.border > 0)
    v.background:SetTexture(ns.Media("statusbar", p.backgroundTexture, p.backgroundPath))
    v.background:SetVertexColor(unpack(p.backgroundColor))
    -- Fills side by side, as on the bar, in the order liveFills gives them.
    local inset = min(ns.Pixels(v.box, p.padding) + ns.Border(v.box, p.border), min(bw, bh) / 2 - 1)
    local thin = ns.Pixels(v.box, 1)
    local iw, ih = bw - inset * 2, bh - inset * 2
    local horizontal = p.orientation == "HORIZONTAL"
    local texture = ns.Media("statusbar", p.texture, p.texturePath)
    local fills, start = spec.liveFills(p), 0
    for i, entry in ipairs(fills) do
        local fill, size = v.fills[i], entry[2]
        if not fill then fill = v.box:CreateTexture(nil, "ARTWORK", nil, i); v.fills[i] = fill end
        fill:SetShown(size > 0)
        if size > 0 then
            -- How far from the left (or bottom) the fill starts.
            local from = p.reverse and 1 - start - size or start
            fill:SetTexture(texture)
            fill:SetVertexColor(unpack(M:BarColor(entry[1])))
            fill:ClearAllPoints()
            if horizontal then
                fill:SetPoint("BOTTOMLEFT", v.box, "BOTTOMLEFT", inset + iw * from, inset)
                fill:SetSize(iw * size, ih)
                fill:SetTexCoord(from, from + size, 0, 1)
            else
                fill:SetPoint("BOTTOMLEFT", v.box, "BOTTOMLEFT", inset, inset + ih * from)
                fill:SetSize(iw, ih * size)
                fill:SetTexCoord(0, 1, 1 - from - size, 1 - from)
            end
        end
        start = start + size
    end
    -- The spark at the first fill's end.
    v.spark:SetShown(p.spark)
    if p.spark then
        local edge = p.reverse and 1 - fills[1][2] or fills[1][2]
        v.spark:SetVertexColor(unpack(p.sparkColor))
        v.spark:ClearAllPoints()
        if horizontal then
            v.spark:SetSize(p.sparkWidth, ih)
            v.spark:SetPoint("CENTER", v.box, "BOTTOMLEFT", inset + iw * edge, inset + ih / 2)
        else
            v.spark:SetSize(iw, p.sparkWidth)
            v.spark:SetPoint("CENTER", v.box, "BOTTOMLEFT", inset + iw / 2, inset + ih * edge)
        end
    end
    for i = 1, 39 do
        local tick = v.ticks[i]
        if i < p.ticks then
            if not tick then
                tick = v.overlay:CreateTexture(nil, "ARTWORK")
                tick:SetTexture(ns.WHITE)
                v.ticks[i] = tick
            end
            tick:SetVertexColor(unpack(p.tickColor))
            tick:ClearAllPoints()
            if horizontal then
                tick:SetSize(thin, ih); tick:SetPoint("BOTTOMLEFT", v.box, "BOTTOMLEFT", inset + iw * i / p.ticks, inset)
            else
                tick:SetSize(iw, thin); tick:SetPoint("BOTTOMLEFT", v.box, "BOTTOMLEFT", inset, inset + ih * i / p.ticks)
            end
            tick:Show()
        elseif tick then tick:Hide() end
    end
    -- Labels, and the area they and the bar cover (from the bar's bottom left), to fit it all in the preview.
    local tokens = spec.sample(p)
    local left, right, bottom, top = 0, bw, 0, bh
    local focus = path and path[1] == "texts" and path[2]
    v.focus:Hide()
    for key, fs in pairs(v.labels) do
        local t = p.texts[key]
        fs:SetShown(t.enabled)
        if t.enabled then
            M:StyleLabel(fs, t, p, v.box)
            fs:SetText(((t.colorNumbers and M:PaintTemplate(t.template) or t.template):gsub("{(%a+)}", tokens)))
            local lw, lh = t.width > 0 and t.width or fs:GetStringWidth(), fs:GetStringHeight()
            local fx, fy = Along(t.point, "LEFT", "RIGHT"), Along(t.point, "BOTTOM", "TOP")
            local x0, y0 = bw * fx + t.x - lw * fx, bh * fy + t.y - lh * fy
            left, right = min(left, x0), max(right, x0 + lw)
            bottom, top = min(bottom, y0), max(top, y0 + lh)
            if key == focus then
                v.focus:ClearAllPoints()
                v.focus:SetPoint("BOTTOMLEFT", v.box, "BOTTOMLEFT", x0 - 4, y0 - 2)
                v.focus:SetSize(lw + 8, lh + 4)
                v.focus:Show()
            end
        end
    end
    -- A note under the bar: on the Visibility page what fades or hides it, and whether it's drawn smaller than its Scale
    -- to fit. Room is kept for it only while it shows.
    local note = path and path[1] == "visibility" and PreviewVisibility(p)
    local fit = min((width - 24) / (right - left), (height - 20) / (top - bottom))
    local room = 0
    if note or fit < p.scale then
        room = 14
        fit = min(fit, (height - 20 - room) / (top - bottom))
        if fit < p.scale then note = note and note .. ". Shown smaller to fit" or "Shown smaller to fit" end
    end
    -- Made the first time it's needed, and only shown or hidden when that changes.
    if note then
        if not v.note then
            v.note = ns.Widgets.Text(frame, "GameFontDisableSmall", ns.Widgets.C.muted, "CENTER")
            v.note:SetPoint("BOTTOM", 0, 4)
        end
        v.note:SetText(note)
        if not v.noteShown then v.noteShown = true; v.note:Show() end
    elseif v.noteShown then
        v.noteShown = false
        v.note:Hide()
    end
    -- At the bar's own scale, smaller only to fit, centered.
    local scale = max(0.2, min(p.scale, fit))
    v.box:SetScale(scale)
    v.box:ClearAllPoints()
    v.box:SetPoint("BOTTOMLEFT", frame, "CENTER", -(left + right) / 2, (room / 2) / scale - (bottom + top) / 2)
end

-- Gives tracker M its settings pages (built when first opened) and previews. spec:
--   tokens        the readouts' help, under Text labels and on each label's Text
--   hidden        the Visibility page's status for each HiddenReason
--   hideMax       { name, description } of the Hide section's first toggle
--   unit          "XP" or "rep", in the Session page's text
--   previewDesc, hideGame, click, tooltipDesc, sparkDesc: Preview's description, the name of the toggle hiding the
--                 game's bar, what right-click shows, and the Tooltip and Spark toggles' descriptions
--   labels        { key, page name } of each text label, in order
--   extend(h, options)  adds the tracker's own rows; h has option, toggle, color, with, section, whenSet, whenUnset
--   previewKey    the field on the tweak list's preview frame that keeps its parts
--   previewFills  { BarColor key, fraction, setting that shows it (nil: always) } per fill, lowest first; the last is
--                 the main fill, which the spark and percentage follow
--   previewText   the tweak list preview's left label
--   liveFills(p)  the live preview's fills in bar order, { BarColor key, size }; the spark follows the first
--   sample(p)     the live preview's readouts
function ns.TrackerOptions(M, spec)
    M.BuildOptions = function(self) return BuildOptions(self, spec) end
    M.DrawPreview = function(self, frame) return DrawPreview(self, spec, frame) end
    M.info.livePreview = function(frame, width, height, path) return DrawLivePreview(M, spec, frame, width, height, path) end
    -- The bar is wide: its preview goes above the settings.
    M.info.previewDock = "top"
end

local SAMPLE = { level = 32, xp = 6500, cap = 10000, rested = 2200, quest = 1200, seconds = 1800, gained = 14000,
    levelTime = 5400, played = 363000 }
local sampleTokens = {}
ns.TrackerOptions(X, {
    -- "||" displays a literal pipe; a bare "|n" would render as a line break.
    tokens = "Tokens:\n{level}\n{xp}  {max}  {remaining}  {percent}  {remainingpercent}\n{rested}  {restedpercent}  rested XP\n"
        .. "{quest}  {questpercent}  completed quest XP\n{rate} XP per hour,  {ttl} time to level\n{session}  {gained}  session time and XP\n"
        .. "{leveltime}  {played}  time this level and in total\n{status}  \"Max level\" at maximum level\n\n||n starts a new line.",
    hidden = { off = "off: turn on Show XP Bar on the General page", max = "hidden at maximum level", xpoff = "hidden while your XP is turned off", dungeon = "hidden in a dungeon",
        raid = "hidden in a raid", combat = "hidden in combat" },
    hideMax = { "At Max Level", "Also while your XP is turned off." },
    unit = "XP",
    previewDesc = "Shows sample data, so you can style the bar at any level. Turns off on /reload.",
    hideGame = "Hide the game's XP bar",
    click = "right-click settings",
    tooltipDesc = "Shows XP details when you point at the bar, unless it's locked with Click-through on.",
    sparkDesc = "A bright line at the end of the XP fill.",
    labels = { { "level", "Level" }, { "progress", "XP progress" }, { "percent", "Percentage" },
        { "rate", "XP/hour & time to level" }, { "bonus", "Rested & quest XP" },
        { "session", "Session" }, { "levelTime", "Level time" }, { "total", "Total played" } },
    extend = function(h, options)
        local bar = options.args.general.args.bar.args
        bar.showBar = h.toggle("showBar", "Show XP Bar", 0,
            "Off, there's no bar and nothing is counted, for using Kills to level alone.")
        bar.preview.disabled = h.whenUnset("showBar")
        options.args.general.args.presets = h.section("Presets", 3, {
            minimal = { type = "execute", name = "Minimal", order = 1, confirm = true,
                desc = "Solid texture, 16 px height, no divisions or spark.",
                func = function()
                    local p = X.db.profile; p.texture, p.texturePath, p.height, p.ticks, p.spark = "Solid", "", 16, 0, false; X:Apply()
                end },
        })
        options.args.general.args.tooltips = h.section("Mob tooltips", 4, {
            killsToLevel = h.toggle("killsToLevel", "Kills to level", 1,
                "Mob tooltips show about how many more kills of that mob you need to reach your next level."),
        })
        local style = options.args.style.args
        style.colors.args.xpColor = h.color("xpColor", "XP", 1)
        style.colors.args.classColor = h.toggle("classColor", "Class color", 2)
        style.projections = h.section("Rested & quest XP", 3, {
            showRested = h.toggle("showRested", "Rested XP", 1, "Shades the bonus XP rested will add."),
            restedColor = h.with(h.color("restedColor", "Rested color", 2), { disabled = h.whenUnset("showRested") }),
            showQuests = h.toggle("showQuests", "Completed quests", 3,
                "Shades the XP from quests ready to turn in. Uses Questie's estimates when the game has no reward."),
            questColor = h.with(h.color("questColor", "Quest color", 4), { disabled = h.whenUnset("showQuests") }),
        })
        local numbers = options.args.fonts.args.numbers.args
        numbers.restedNumberColor = h.color("restedNumberColor", "Rested numbers", 5)
        numbers.questNumberColor = h.color("questNumberColor", "Quest numbers", 6)
    end,
    previewKey = "hstXP",
    previewFills = { { "quest", 0.84, "showQuests" }, { "rested", 0.72, "showRested" }, { "xp", 0.62 } },
    previewText = "Lv 32",
    liveFills = function(p)
        local s = SAMPLE
        local xp = s.xp / s.cap
        local rested = p.showRested and min(1 - xp, s.rested / s.cap) or 0
        local quest = p.showQuests and min(1 - xp - rested, s.quest / s.cap) or 0
        return { { "xp", xp }, { "rested", rested }, { "quest", quest } }
    end,
    sample = function(p)
        local t, s = sampleTokens, SAMPLE
        local percent = "%." .. p.decimals .. "f"
        local rate = s.gained / s.seconds * 3600
        t.level, t.xp, t.max = tostring(s.level), X:FormatNumber(s.xp), X:FormatNumber(s.cap)
        t.remaining, t.gained = X:FormatNumber(s.cap - s.xp), X:FormatNumber(s.gained)
        t.percent, t.remainingpercent = percent:format(s.xp / s.cap * 100), percent:format((s.cap - s.xp) / s.cap * 100)
        t.rested, t.restedpercent = X:FormatNumber(s.rested), percent:format(s.rested / s.cap * 100)
        t.quest, t.questpercent = X:FormatNumber(s.quest), percent:format(s.quest / s.cap * 100)
        t.rate, t.ttl = X:FormatNumber(rate), X:FormatTime((s.cap - s.xp) / rate * 3600)
        t.session, t.leveltime, t.played = X:FormatTime(s.seconds), X:FormatTime(s.levelTime), X:FormatTime(s.played)
        t.status = ""
        return t
    end,
})
