-- Rep Tracker settings and previews, built as the XP Tracker's (ns.TrackerOptions, XPTrackerOptions.lua).
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local R = ns.RepTracker

local SAMPLE = { name = "Stormwind", standing = 6, rep = 6500, cap = 12000, seconds = 1800, gained = 1400 }
local sampleTokens = {}
ns.TrackerOptions(R, {
    tokens = "Tokens:\n{name}  {standing}  {next}  faction, standing and the next one\n"
        .. "{rep}  {max}  {remaining}  {percent}  {remainingpercent}\n{rate} rep per hour,  {ttl} time to the next standing\n"
        .. "{session}  {gained}  session time and rep\n\n||n starts a new line.",
    hidden = { none = "hidden: no faction to track", max = "hidden at Exalted", dungeon = "hidden in a dungeon",
        raid = "hidden in a raid", combat = "hidden in combat" },
    hideMax = { "At Exalted" },
    unit = "rep",
    previewDesc = "Shows sample data. Turns off on /reload.",
    hideGame = "Hide the game's rep bar",
    click = "right-click menu",
    labels = { { "name", "Faction" }, { "progress", "Rep progress" }, { "percent", "Percentage" },
        { "rate", "Rep/hour" }, { "standing", "Standing" }, { "session", "Session" },
        { "next", "Time to Next" } },
    extend = function(h, options)
        -- Also in the bar's right-click menu, which a hidden bar (no faction to track) can't open.
        options.args.general.args.bar.args.faction = { type = "select", name = "Faction", order = 0,
            desc = "Watched faction follows the one the game's reputation bar shows.",
            values = function() return R:FactionChoices().values end,
            sorting = function() return R:FactionChoices().order end,
            get = function() return R.db.char.factionID end,
            set = function(_, id) R:Track(id) end }
        local colors = options.args.style.args.colors.args
        colors.standingColor = h.toggle("standingColor", "Standing color", 1, "Red when hostile, green when friendly, as the game colors it.")
        colors.repColor = h.with(h.color("repColor", "Reputation", 2), { disabled = h.whenSet("standingColor") })
    end,
    previewKey = "hstRep",
    -- Honored.
    previewFills = { { 6, 0.54 } },
    previewText = "Stormwind",
    liveFills = function() return { { SAMPLE.standing, SAMPLE.rep / SAMPLE.cap } } end,
    sample = function(p)
        local t, s = sampleTokens, SAMPLE
        local percent = "%." .. p.decimals .. "f"
        local rate = s.gained / s.seconds * 3600
        t.name, t.standing, t.next = s.name, _G["FACTION_STANDING_LABEL" .. s.standing],
            _G["FACTION_STANDING_LABEL" .. (s.standing + 1)]
        t.rep, t.max, t.remaining = R:FormatNumber(s.rep), R:FormatNumber(s.cap), R:FormatNumber(s.cap - s.rep)
        t.gained = R:FormatNumber(s.gained)
        t.percent, t.remainingpercent = percent:format(s.rep / s.cap * 100), percent:format((s.cap - s.rep) / s.cap * 100)
        t.rate, t.ttl = R:FormatNumber(rate), R:FormatTime((s.cap - s.rep) / rate * 3600)
        t.session = R:FormatTime(s.seconds)
        return t
    end,
})
