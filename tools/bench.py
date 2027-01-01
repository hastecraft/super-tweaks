"""Work per operation on the addon's hot paths, counted in the mocked Lua 5.1 runtime (tools/mockgame) that loads the
real addon files: game API calls, widget calls, frames and regions created, Lua memory allocated, and handlers (calls
from the game into the addon: events, scripts, timers, hooks). Scenarios drive the addon as the game does: events go
to every frame registered for them, rendered frames run the OnUpdate scripts of visible frames, timers run when due.
These are counts in a mock, not milliseconds in the game: compare two versions with them. Allocation is Lua plus a
little mock storage after a matched control ("net mock B"), deterministic but not the addon's exact garbage. Cold
(first run) and warmed scenarios are labeled. Sections cover each tweak, every tweak on at once and every tweak off.

Usage: python tools/bench.py [--detail | --json]
  --detail            also lists which calls each operation made, and globals the addon looked up that no mock
                      defines (a game function missing from the mocks sends the addon down another path)
  --json              writes {"scenario": {"api", "widget", "frames", "regions", "bytes", "handlers", "runs"}} to
                      stdout instead of the report (per run; "runs" is how many were measured; errors go to stderr).
                      Compare two such files with tools/bench_compare.py.
  HST_ROOT=<folder>   measures another copy of the addon with this bench and its mocks (an older commit exported with
                      `git archive <commit> HastesSuperTweaks | tar -x -C <folder>`), for a before/after.
Exits 1 when a scenario fails (an error in the addon or the scenario) or two scenarios share a name."""
import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent / 'mockgame'
ROOT = Path(os.environ.get('HST_ROOT') or HERE.parent.parent)
os.environ['HST_ADDON_DIR'] = str(ROOT / 'HastesSuperTweaks')
# Every copy is measured with this bench's mocks and scenarios, so two versions differ only in the addon.
sys.path.insert(0, str(HERE))
import harness  # noqa: E402
from shared_fixtures import MENU_MOCKS, TOOLTIP_MOCKS, SIMPLE_MOCKS, BREATH_MOCKS, SWING_MOCKS, DRUID_MOCKS, SETTINGS_MOCKS  # noqa: E402

DETAIL, JSON = '--detail' in sys.argv, '--json' in sys.argv
COUNTERS = (HERE / 'benchmark_mocks.lua').read_text(encoding='utf-8')
LINE = '%-58s %7.1f API  %7.1f widget calls  %5.1f frames  %5.1f regions  %8.0f net mock B  %5.1f handlers'
METRICS = ('api', 'widget', 'frames', 'regions', 'bytes', 'handlers')


def mock(name):
    return (HERE / name).read_text(encoding='utf-8')


class Report:
    def __init__(self):
        self.results, self.failures = {}, []

    def emit(self, kind, label, *values):
        if kind == 'section':
            if not JSON:
                print('-- ' + label)
        elif kind == 'error':
            self.fail(label, values[0])
        elif label in self.results:
            self.fail(label, 'another scenario has this name')
        else:
            *numbers, runs, detail = values
            result = {key: round(value, 1 if key == 'bytes' else 3) for key, value in zip(METRICS, numbers)}
            result['runs'] = int(runs)
            self.results[label] = result
            if not JSON:
                print(LINE % (label, *numbers))
                if detail:
                    print('\n'.join('      ' + line for line in detail.split('\n')))

    def fail(self, label, message):
        self.failures.append(label)
        print(f'FAILED {label}: {message}', file=sys.stderr)


REPORT = Report()

# Shared by every scenario script.
HELPERS = r'''
local HST = HastesSuperTweaks
local function mod(key) return HST:GetModule(key) end
-- An event for one tweak only: delivered to its own event frame if that's registered for it, as the game would.
local function Send(key, event, ...)
    if KNOWN_EVENTS and not KNOWN_EVENTS[event] then error('Unknown event: ' .. event, 2) end
    local f = mod(key).events
    local units = f and rawget(f, 'events')[event]
    local unit = ...
    if units and (units == true or units[1] == unit or units[2] == unit) then return CallIn(f.scripts.OnEvent, f, event, ...) end
end
-- A chat event's payload, as the game sends it.
local function Chat(text, sender)
    return text, sender, '', '', sender, '', 0, 0, '', 0, 1, 'Player-1', 0, false, false, false, false
end
-- Turns tweaks on or off.
local function Enable(keys, on) for _, key in ipairs(keys) do HST:SetFeatureEnabled(key, on) end end
-- Only these tweaks on (none without keys), so a runtime measures them alone: no other tweak's events or timers.
local function Only(keys)
    local wanted = {}
    for _, key in ipairs(keys or {}) do wanted[key] = true end
    for _, m in ipairs(HST:Features()) do HST:SetFeatureEnabled(m:GetName(), wanted[m:GetName()] == true) end
end
local FRAME = 1 / 64 -- a rendered frame at 64 fps (exact in binary, so the clock never drifts)
local function Seconds(n) for _ = 1, n * 64 do RenderFrame(FRAME) end end
'''

# Counters are installed before the TOC files load. Keep that cold work separate from ADDON_LOADED/PLAYER_LOGIN;
# memory here includes compiling the embedded libraries and addon chunks, as well as executing them.
FILE_LOAD = r'''
local loadMemory
function finish_file_load()
    local bytes = (collectgarbage('count') - loadMemory) * 1024
    collectgarbage('restart')
    local api, widget = 0, 0
    for _, count in pairs(API) do api = api + count end
    for _, count in pairs(WIDGET) do widget = widget + count end
    Section('Addon files (cold load, including embedded libraries)')
    EMIT('result', 'Addon files: cold load, before login', api, widget, CREATED.frames, CREATED.regions,
        bytes, ADDON_CALLS, 1, DETAIL and 'allocation includes compiled chunks and embedded libraries' or nil)
end
collectgarbage(); collectgarbage(); collectgarbage('stop')
loadMemory = collectgarbage('count')
'''

# The main runtime: every tweak's mocks at once (fixtures, then full_mocks.lua), with the tweaks on by default and those
# listed here; each section measures one tweak's own work, delivering events to that tweak alone.
MAIN = r'''
state.level, state.cap, state.xp, state.rested = 30, 10000, 2500, 300
state.inGuild, MY_GUILD = true, true
state.roster = {}
for i = 1, 200 do state.roster[i] = { name = 'Member' .. i .. '-TestRealm', rank = 'Member', note = 'Note ' .. i, officerNote = 'Alt of ' .. i } end
state.roster[100] = { name = 'Thrall-TestRealm', rank = 'Officer', note = 'Main tank', officerNote = 'Raid lead' }
-- A leveling quest log: 20 quests worth XP.
state.quests = {}
for i = 1, 20 do state.quests[i] = { questID = 700 + i, title = 'Quest ' .. i, reward = 500 + 10 * i } end
Enable({ 'LootWindow', 'ConsumableMacros', 'SpellRanks' }, true)
if HST:GetModule('FastLoot', true) then Enable({ 'FastLoot' }, true) end
if HST:GetModule('EnemyAlerter', true) then Enable({ 'EnemyAlerter' }, false) end -- not in older copies
-- A returning account: the setup wizard, which opens over the screen at an account's first login, stays closed, and so
-- does what's new, which it has seen.
HST.db.global.introduced = true
HST.db.global.whatsNewSeen = HST.whatsNewRelease
Dispatch('PLAYER_ENTERING_WORLD', true, false)
AdvanceTime(10)
local X, T = mod('XPTracker'), mod('Tooltip')
X.db.char.session.seconds, X.db.char.session.gained, X.db.char.levelTime, X.db.char.played = 4000, 5000, 5000, 400000
X.db.profile.locked = true
X:Apply()

Section('XP Tracker', function()
    Measure('XP bar: one-second tick, nothing changed', 300, function() AdvanceTime(1) end)
    state.xp = 2600
    Measure('XP bar: XP gain (event + 0.1 s settle)', 100, function()
        state.xp = state.xp + 10; Send('XPTracker', 'PLAYER_XP_UPDATE', 'player'); AdvanceTime(0.1)
    end)
    Measure('XP bar: combat start + end', 100, function()
        Send('XPTracker', 'PLAYER_REGEN_DISABLED'); Send('XPTracker', 'PLAYER_REGEN_ENABLED')
    end)
    Measure('XP bar: rested XP changed', 100, function() state.rested = state.rested + 1; Send('XPTracker', 'UPDATE_EXHAUSTION') end)
    Measure('XP bar: zone change', 100, function() Send('XPTracker', 'ZONE_CHANGED_NEW_AREA') end)
    Measure('XP bar: quest log update, then a tick (20 quests)', 100, function()
        Send('XPTracker', 'QUEST_LOG_UPDATE'); AdvanceTime(1)
    end)
    -- Nothing on the bar shows completed quests' XP: no shading, no label with it.
    local bonus = X.db.profile.texts.bonus.template
    X.db.profile.showQuests, X.db.profile.texts.bonus.template = false, 'Rested {rested}'
    X:Apply()
    Measure('XP bar: quest log update, then a tick, quest XP not shown', 100, function()
        Send('XPTracker', 'QUEST_LOG_UPDATE'); AdvanceTime(1)
    end)
    X.db.profile.showQuests, X.db.profile.texts.bonus.template = true, bonus
    X:Apply()
    Script(X.frame, 'OnEnter')
    Measure('XP bar: one-second tick while hovered', 100, function() AdvanceTime(1) end)
    Script(X.frame, 'OnLeave')
    local level, cap = state.level, state.cap
    state.level, state.cap = 60, 0; Send('XPTracker', 'PLAYER_LEVEL_UP', 60); AdvanceTime(1)
    Measure('XP bar hidden at max level: one-second tick', 300, function() AdvanceTime(1) end)
    Measure('XP bar hidden at max level: combat start + end', 100, function()
        Send('XPTracker', 'PLAYER_REGEN_DISABLED'); Send('XPTracker', 'PLAYER_REGEN_ENABLED')
    end)
    state.level, state.cap = level, cap; Send('XPTracker', 'PLAYER_LEVEL_UP', level); AdvanceTime(1)
end)
-- The XP bar's ticker would run in every later scenario that lets time pass; those measure other tweaks.
HST:SetFeatureEnabled('XPTracker', false)

-- The watched faction is the mocks' (REP in full_mocks.lua): Stormwind, Honored.
Section('Rep Tracker', function()
    Enable({ 'RepTracker' }, true)
    local R, watched = mod('RepTracker'), REP[REP.watched]
    R.db.char.session.seconds, R.db.char.session.gained = 4000, 5000
    AdvanceTime(1)
    assert(R.frame:IsShown(), 'the bar shows the watched faction')
    Measure('Rep bar: one-second tick, nothing changed', 300, function() AdvanceTime(1) end)
    Measure('Rep bar: rep gain (event + 0.1 s settle)', 100, function()
        watched.currentStanding = watched.currentStanding + 5; Send('RepTracker', 'UPDATE_FACTION'); AdvanceTime(0.1)
    end)
    Measure('Rep bar: another faction\'s rep changed (event + 0.1 s settle)', 100, function()
        Send('RepTracker', 'UPDATE_FACTION'); AdvanceTime(0.1)
    end)
    Measure('Rep bar: combat start + end', 100, function()
        Send('RepTracker', 'PLAYER_REGEN_DISABLED'); Send('RepTracker', 'PLAYER_REGEN_ENABLED')
    end)
    Measure('Rep bar: zone change', 100, function() Send('RepTracker', 'ZONE_CHANGED_NEW_AREA') end)
    Script(R.frame, 'OnEnter')
    Measure('Rep bar: one-second tick while hovered', 100, function() AdvanceTime(1) end)
    Script(R.frame, 'OnLeave')
    REP.watched = nil; Send('RepTracker', 'UPDATE_FACTION'); AdvanceTime(1)
    assert(not R.frame:IsShown(), 'no faction to track hides the bar')
    Measure('Rep bar hidden with no faction: one-second tick', 300, function() AdvanceTime(1) end)
    Measure('Rep bar hidden with no faction: combat start + end', 100, function()
        Send('RepTracker', 'PLAYER_REGEN_DISABLED'); Send('RepTracker', 'PLAYER_REGEN_ENABLED')
    end)
    REP.watched = 72; Send('RepTracker', 'UPDATE_FACTION'); AdvanceTime(1)
    -- Its ticker would run in every later scenario that lets time pass.
    Enable({ 'RepTracker' }, false)
end)

Section('Instance Tracker', function()
    state.money, state.groupSize = 50000, 5
    -- The party's members, with GUIDs as the game gives them.
    for i = 1, 4 do UNITS['party' .. i] = { guid = 'Player-' .. (20 + i), player = true, class = 'MAGE' } end
    Measure('Instance Tracker: XP gain outside an instance', 100, function()
        state.xp = state.xp + 10; Send('InstanceTracker', 'PLAYER_XP_UPDATE', 'player')
    end)
    state.instanceType, state.instanceName, state.instanceID = 'party', 'The Deadmines', 36
    -- The item looted below: the game knows an item you've just looted, its quality too.
    ITEMS[2169] = { name = 'Buzzer Blade', quality = 2 }
    Send('InstanceTracker', 'PLAYER_ENTERING_WORLD', false, false)
    Measure('Instance Tracker: XP gain inside an instance', 100, function()
        state.xp = state.xp + 10; Send('InstanceTracker', 'PLAYER_XP_UPDATE', 'player')
    end)
    Measure('Instance Tracker: a kill message', 100, function()
        Send('InstanceTracker', 'CHAT_MSG_COMBAT_XP_GAIN', Chat('Defias Pillager dies, you gain 120 experience.'))
    end)
    Measure('Instance Tracker: a loot message', 100, function()
        Send('InstanceTracker', 'CHAT_MSG_LOOT', Chat('You receive loot: |cff1eff00|Hitem:2169::::::::30:::::|h[Buzzer Blade]|h|r.'))
    end)
    Measure('Instance Tracker: a reputation message', 100, function()
        Send('InstanceTracker', 'CHAT_MSG_COMBAT_FACTION_CHANGE', Chat('Reputation with Stormwind increased by 15.'))
    end)
    Measure('Instance Tracker: money changed', 100, function()
        state.money = state.money + 50; Send('InstanceTracker', 'PLAYER_MONEY')
    end)
    Measure('Instance Tracker: group roster update (5 players)', 100, function() Send('InstanceTracker', 'GROUP_ROSTER_UPDATE') end)
    Measure('Instance Tracker: target changed, instance ID unknown', 100, function() Send('InstanceTracker', 'PLAYER_TARGET_CHANGED') end)
    -- With its window open: the run's events are drawn at the window's next look, a second apart.
    local I = mod('InstanceTracker')
    I:Toggle()
    AdvanceTime(1)
    Measure('Instance Tracker window open: a kill and its XP, then the one-second look', 100, function()
        Send('InstanceTracker', 'CHAT_MSG_COMBAT_XP_GAIN', Chat('Defias Pillager dies, you gain 120 experience.'))
        state.xp = state.xp + 10; Send('InstanceTracker', 'PLAYER_XP_UPDATE', 'player')
        AdvanceTime(1)
    end)
    Measure('Instance Tracker window open: one-second look, nothing happened', 100, function() AdvanceTime(1) end)
    I.Window.Close()
    state.instanceType, state.instanceName, state.instanceID = 'none', nil, nil
    Send('InstanceTracker', 'PLAYER_ENTERING_WORLD', false, false)
    Measure('Instance Tracker: zone change outside an instance', 100, function() Send('InstanceTracker', 'ZONE_CHANGED_NEW_AREA') end)
    state.groupSize = 0
    ITEMS[2169] = nil
    for i = 1, 4 do UNITS['party' .. i] = nil end
end)

Section('Dungeon Timer', function()
    local standalone = HST:GetModule('DungeonTimer', true)
    local T
    local function sendTimer(event, ...)
        if standalone then return Send('DungeonTimer', event, ...) end
        local f = T.events
        if f and f.events[event] and f.scripts.OnEvent then CallIn(f.scripts.OnEvent, f, event, ...) end
    end
    if standalone then
        Enable({ 'DungeonTimer' }, true)
        T = standalone
    else
        local I = mod('InstanceTracker')
        T = I.Timer
        I.db.profile.timer.enabled = true
        I:Apply()
    end
    Measure('Dungeon Timer: zone change outside an instance', 100, function() sendTimer('ZONE_CHANGED_NEW_AREA') end)
    state.money = 50000
    state.instanceType, state.instanceName, state.instanceID = 'party', 'The Deadmines', 36
    -- The item looted below: the game knows an item you've just looted. The one after it isn't loaded yet.
    local blade = { name = 'Buzzer Blade' }
    ITEMS[2169], ITEMS[2170] = blade, nil
    sendTimer('PLAYER_ENTERING_WORLD', false, false)
    assert(T.live and T.frame:IsShown(), 'the timer shows inside the instance')
    Measure('Dungeon Timer: one-second tick', 300, function() AdvanceTime(1) end)
    Measure('Dungeon Timer: zone change inside the instance', 100, function() sendTimer('ZONE_CHANGED_NEW_AREA') end)
    Measure('Dungeon Timer: money looted', 100, function()
        state.money = state.money + 50; sendTimer('PLAYER_MONEY')
    end)
    Measure('Dungeon Timer: a loot message', 100, function()
        sendTimer('CHAT_MSG_LOOT', Chat('You receive loot: |cff1eff00|Hitem:2169::::::::30:::::|h[Buzzer Blade]|h|r.'))
    end)
    Measure('Dungeon Timer: loot the game hasn\'t loaded, then has', 100, function()
        ITEMS[2170] = nil
        sendTimer('CHAT_MSG_LOOT', Chat('You receive loot: |cff1eff00|Hitem:2170::::::::30:::::|h[Buzzer Blade]|h|r.'))
        ITEMS[2170] = blade
        sendTimer('GET_ITEM_INFO_RECEIVED', 2170, true)
    end)
    Measure('Dungeon Timer: a death', 100, function() sendTimer('PLAYER_DEAD') end)
    Measure('Dungeon Timer: money and loot, then a tick', 100, function()
        state.money = state.money + 50; sendTimer('PLAYER_MONEY')
        sendTimer('CHAT_MSG_LOOT', Chat('You receive loot: |cff1eff00|Hitem:2169::::::::30:::::|h[Buzzer Blade]|h|r.'))
        AdvanceTime(1)
    end)
    -- Every boss of the instance once (so no warm-up kills), the last ending the run; the game sends both events for
    -- a kill.
    local bosses, killed = { 2741, 2742, 3676, 2743, 2744, 2745, 2746, 2747 }, 0
    Measure('Dungeon Timer: a boss kill (both events)', #bosses, function()
        killed = killed + 1
        sendTimer('BOSS_KILL', bosses[killed], 'Boss')
        sendTimer('ENCOUNTER_END', bosses[killed], 'Boss', 1, 5, 1)
    end, 0)
    assert(T.run.done and T.db.global.best[36].total == T.run.done, 'the run ends with its last boss')
    Measure('Dungeon Timer: a wipe (encounter ended, boss alive)', 100, function()
        sendTimer('ENCOUNTER_END', 2747, 'Edwin VanCleef', 1, 5, 0)
    end)
    Measure('Dungeon Timer: one-second tick, run done', 100, function() AdvanceTime(1) end)
    state.instanceType, state.instanceName, state.instanceID = 'none', nil, nil
    sendTimer('PLAYER_ENTERING_WORLD', false, false)
    ITEMS[2169], ITEMS[2170] = nil, nil
    if standalone then
        Enable({ 'DungeonTimer' }, false)
    else
        local I = mod('InstanceTracker')
        I.db.profile.timer.enabled = false
        I:Apply()
    end
end)

Section('Better Ready Check', function()
    Enable({ 'ReadyCheck' }, true)
    local R = mod('ReadyCheck')
    state.groupSize = 5
    -- A party of five priests with Fortitude and food; each counted buff an aura instance.
    local buffs = {
        { spellId = 21562, name = 'Prayer of Fortitude', icon = 135941, expirationTime = 3600, auraInstanceID = 1 },
        { spellId = 19705, name = 'Well Fed', icon = 136000, expirationTime = 1800, auraInstanceID = 2 },
        { spellId = 1, name = 'Something Else', icon = 1, expirationTime = 0, auraInstanceID = 3 },
    }
    for i = 1, 4 do UNITS['party' .. i] = { guid = 'Player-' .. (30 + i), player = true, class = 'PRIEST', buffs = buffs } end
    UNITS.player.buffs = buffs
    local other = { addedAuras = { { spellId = 1, name = 'Something Else', auraInstanceID = 4 } } }
    local counted = { updatedAuraInstanceIDs = { 1 } }
    Measure("Better Ready Check, no window: a member's aura change", 100, function()
        Send('ReadyCheck', 'UNIT_AURA', 'party1', other)
    end)
    Measure('Better Ready Check: a ready check opens and closes, party of five', 20, function()
        Send('ReadyCheck', 'READY_CHECK', 'Thrall', 30)
        RenderFrame(FRAME)
        R:Close()
    end)
    Send('ReadyCheck', 'READY_CHECK', 'Thrall', 30)
    RenderFrame(FRAME)
    Measure("Better Ready Check: an aura change that isn't counted, then a frame", 100, function()
        Send('ReadyCheck', 'UNIT_AURA', 'party1', other)
        RenderFrame(FRAME)
    end)
    Measure('Better Ready Check: a counted buff changes, then a frame', 100, function()
        Send('ReadyCheck', 'UNIT_AURA', 'party1', counted)
        RenderFrame(FRAME)
    end)
    Measure('Better Ready Check: an answer, then a frame', 100, function()
        READY.party2 = READY.party2 == 'ready' and 'notready' or 'ready'
        Send('ReadyCheck', 'READY_CHECK_CONFIRM', 'party2', true)
        RenderFrame(FRAME)
    end)
    Measure('Better Ready Check: one second open', 20, function() Seconds(1) end)
    R:Close()
    READY.party2 = nil
    for i = 1, 4 do UNITS['party' .. i] = nil end
    -- A raid of forty, the window open on a check.
    state.groupSize, state.raidGroup = 40, true
    for i = 1, 40 do UNITS['raid' .. i] = { guid = 'Player-' .. (100 + i), player = true, class = 'PRIEST', buffs = buffs } end
    Send('ReadyCheck', 'GROUP_ROSTER_UPDATE')
    Send('ReadyCheck', 'READY_CHECK', 'Thrall', 30)
    RenderFrame(FRAME)
    Measure('Better Ready Check, raid of forty: a counted buff changes, then a frame', 50, function()
        Send('ReadyCheck', 'UNIT_AURA', 'raid7', counted)
        RenderFrame(FRAME)
    end)
    Measure('Better Ready Check, raid of forty: one second open', 10, function() Seconds(1) end)
    if R.Minimize then
        R:Minimize(true)
        Measure('Better Ready Check, raid of forty: one second open, minimized', 10, function() Seconds(1) end)
        R:Minimize(false)
    end
    R:Close()
    for i = 1, 40 do UNITS['raid' .. i] = nil end
    UNITS.player.buffs = nil
    state.groupSize, state.raidGroup = nil, nil
    Send('ReadyCheck', 'GROUP_ROSTER_UPDATE')
    Enable({ 'ReadyCheck' }, false)
end)

Section('Farm Tracker', function()
    Enable({ 'FarmTracker' }, true)
    ITEMS[2169] = { name = 'Buzzer Blade' }
    Send('FarmTracker', 'PLAYER_ENTERING_WORLD', false, false)
    Measure('Farm Tracker: one-second tick', 300, function() AdvanceTime(1) end)
    Measure('Farm Tracker: coin looted', 100, function()
        Send('FarmTracker', 'CHAT_MSG_MONEY', Chat('You loot 2 Silver, 15 Copper'))
    end)
    Measure('Farm Tracker: a loot message', 100, function()
        Send('FarmTracker', 'CHAT_MSG_LOOT', Chat('You receive loot: |cff1eff00|Hitem:2169::::::::30:::::|h[Buzzer Blade]|h|r.'))
    end)
    Measure("Farm Tracker: someone else's loot message", 100, function()
        Send('FarmTracker', 'CHAT_MSG_LOOT', Chat('Thrall receives loot: |cff1eff00|Hitem:2169::::::::30:::::|h[Buzzer Blade]|h|r.'))
    end)
    UNITS.nameplate1 = { guid = 'Creature-0-4372-0-12-40-00002A1', player = false }
    Measure("Farm Tracker: a living mob's nameplate goes", 300, function()
        Send('FarmTracker', 'NAME_PLATE_UNIT_REMOVED', 'nameplate1')
    end)
    UNITS.nameplate1.dead = true
    Measure("Farm Tracker: a dead mob's nameplate goes", 300, function()
        Send('FarmTracker', 'NAME_PLATE_UNIT_REMOVED', 'nameplate1')
    end)
    UNITS.nameplate1 = nil
    local target = UNITS.target
    UNITS.target = { guid = 'Creature-0-4372-0-12-40-00002A2', player = false }
    Send('FarmTracker', 'PLAYER_TARGET_CHANGED')
    Measure("Farm Tracker: your living target's health", 300, function() Send('FarmTracker', 'UNIT_HEALTH', 'target') end)
    UNITS.target = target
    Send('FarmTracker', 'PLAYER_TARGET_CHANGED')
    Measure('Farm Tracker: a kill', 300, function()
        Send('FarmTracker', 'PARTY_KILL', 'Player-4372-0001', 'Creature-0-4372-0-12-40-00002A3')
    end)
    ITEMS[2169] = nil
    Enable({ 'FarmTracker' }, false)
end)

local tip = GameTooltip
-- The game redrawing its tooltip for a unit: cleared, filled in (the post-call hooks), shown.
local function hover(unit, lines)
    tip.unit, tip.lines = unit, #lines
    for i, text in ipairs(lines) do _G['GameTooltipTextLeft' .. i].text = text end
    Script(tip, 'OnTooltipCleared')
    POSTCALLS[Enum.TooltipDataType.Unit](tip, UNIT_DATA[unit])
    blizzardShowTooltip(tip)
end
UNIT_DATA = { mouseover = { guid = UNITS.mouseover.guid }, npc = { guid = UNITS.npc.guid } }
UNITS.mouseover.name = 'Thrall'
UNITS.npc.level, UNITS.npc.name = 30, 'Kobold Miner'
local PLAYER, NPC = { 'Thrall', 'Horde Guard', 'Level 60 Orc Warrior (Player)' }, { 'Kobold Miner', 'Level 30' }
Section('Tooltips', function()
    Measure('Tooltip refresh: guildmate with notes', 300, function() hover('mouseover', PLAYER) end)
    Measure('Tooltip health poll: player, unchanged', 300, function() Script(T.bar, 'OnUpdate', T.POLL) end)
    Measure('Tooltip refresh: mob while leveling', 300, function() hover('npc', NPC) end)
    Measure('Tooltip shown anew: hidden, then a mob', 300, function() blizzardHideTooltip(tip); hover('npc', NPC) end)
    Measure('Tooltip health poll: mob, unchanged', 300, function() Script(T.bar, 'OnUpdate', T.POLL) end)
    Measure('Tooltip health bar: one frame (64 fps)', 448, function() Script(T.bar, 'OnUpdate', FRAME) end)
    Measure('Tooltip health poll: mob health changed', 300, function()
        UNITS.npc.health = UNITS.npc.health == 50 and 49 or 50
        Script(T.bar, 'OnUpdate', T.POLL)
    end)
    SECRET = true
    Measure('Tooltip health poll: hidden health values', 300, function() Script(T.bar, 'OnUpdate', T.POLL) end)
    SECRET = false
    local ktlKey = HST:GetModule('KillsToLevel', true) and 'KillsToLevel' or 'XPTracker'
    state.level, state.cap = 60, 0; Send(ktlKey, 'PLAYER_LEVEL_UP', 60)
    Measure('Tooltip refresh: mob at max level', 300, function() hover('npc', NPC) end)
    state.level, state.cap = 30, 10000; Send(ktlKey, 'PLAYER_LEVEL_UP', 30)
    tip.unit = nil
    Measure('Tooltip cleared and hidden: no unit (items, spells)', 300, function()
        Script(tip, 'OnTooltipCleared'); blizzardHideTooltip(tip); tip.shown = true
    end)
    for _ = 1, 3 do Send('Tooltip', 'GUILD_ROSTER_UPDATE', false) end
    Measure('Guild roster update, then a guildmate tooltip', 50, function()
        Send('Tooltip', 'GUILD_ROSTER_UPDATE', false); hover('mouseover', PLAYER)
    end)
    -- The most one frame does when the notes are due to be read again (a base before 7.2 read the roster at once).
    Measure('Guild notes due again: a guildmate tooltip', 20, function()
        T.notesStale, T.notesRead = true, -math.huge
        hover('mouseover', PLAYER)
    end)
    RunTimers()
    Script(tip, 'OnTooltipCleared'); tip.unit = nil
    -- The game filling in its tooltip for an item (the item post-call hooks): a bag slot redraws its own five times a
    -- second, and moving along the bags shows another item each time. Ore in the bags, bank and account bank.
    ITEM_COUNTS[2770], BANK_COUNTS[2770], ACCOUNT_COUNTS[2770] = 4, 8, 2
    local ORE, CLOTH = { id = 2770 }, { id = 2589 }
    local function itemTip(data)
        local fill = POSTCALLS[Enum.TooltipDataType.Item]
        if fill then fill(tip, data) end
    end
    Measure('Item tooltip refresh: counts line, same item', 300, function() itemTip(ORE) end)
    local n = 0
    Measure('Item tooltip: counts line, another item each time', 300, function()
        n = n + 1
        itemTip(n % 2 == 0 and ORE or CLOTH)
    end)
    -- A tooltip naming its unit by a token the game sends health events for (your target here) is followed by them
    -- instead of polled. Each scenario is a second of the bar's frames (its poll, when it has one) with the events of
    -- that second, so polling and events compare.
    local function barSecond()
        for _ = 1, 64 do
            local poll = rawget(T.bar, 'scripts').OnUpdate
            if poll then CallIn(poll, T.bar, FRAME) end
        end
    end
    local function hurt() UNITS.target.health = UNITS.target.health == 50 and 49 or 50 end
    UNIT_DATA.target = { guid = UNITS.target.guid }
    Measure('Tooltip refresh: your target', 300, function() hover('target', NPC) end)
    Measure('Tooltip on your target: a second, health unchanged', 100, barSecond)
    Measure('Tooltip on your target: a second, health changed once', 100, function()
        hurt(); Dispatch('UNIT_HEALTH', 'target'); barSecond()
    end)
    Measure('Tooltip on your target: a second, tapped by others or not', 100, function()
        UNITS.target.tapped = not UNITS.target.tapped
        Dispatch('UNIT_FACTION', 'target'); barSecond()
    end)
    UNITS.target.tapped = nil
    Measure('Tooltip on your target: a second after targeting it again', 100, function()
        Dispatch('PLAYER_TARGET_CHANGED'); barSecond()
    end)
    Measure('Tooltip switched: a mob (polled), then your target (events)', 100, function()
        hover('npc', NPC); hover('target', NPC)
    end)
    T.db.profile.colorBy = 'HEALTH'; T:Apply()
    Measure('Tooltip on your target, by health: a second, health changed once', 100, function()
        hurt(); Dispatch('UNIT_HEALTH', 'target'); barSecond()
    end)
    SECRET = true
    Measure('Tooltip on your target, by health: a second, hidden health changed once', 100, function()
        hurt(); Dispatch('UNIT_HEALTH', 'target'); barSecond()
    end)
    hover('npc', NPC)
    Measure('Tooltip health poll, by health: hidden health values', 300, function() Script(T.bar, 'OnUpdate', T.POLL) end)
    SECRET = false
    T.db.profile.colorBy = nil; T:Apply()
    Script(tip, 'OnTooltipCleared'); blizzardHideTooltip(tip); tip.shown = true; tip.unit = nil
end)

-- WoW Forever's Recent Allies, which the client of the other scenarios doesn't have (as on Classic Era): the Social
-- window loads them (asking is forbidden to addons, so the mock fails if one does), and they arrive. Jaina is a pinned ally with a note, last met in The Deadmines two
-- days ago; Thrall isn't one. As the game's, GetRecentAllyByGUID makes new tables on every call.
Section('Tooltips: Recent Allies (WoW Forever)', function()
    -- A copy of the addon from before the line (a base to compare with) has nothing to measure here.
    if T.db.profile.recentAllies == nil then return end
    local NOW, ALLY_GUID, loaded = 1760000000, 'Player-2', false
    local serverTime = GetServerTime
    function GetServerTime() return NOW + math.floor(state.time) end
    C_RecentAllies = {
        IsSystemSupported = function() return true end,
        IsSystemEnabled = function() return true end,
        IsRecentAllyDataReady = function() return loaded end,
        TryRequestRecentAlliesData = function() error('only the game may ask for Recent Allies (ADDON_ACTION_FORBIDDEN)') end,
        IsRecentAllyByGUID = function(guid) if loaded then return guid == ALLY_GUID end end,
        GetRecentAllyByGUID = function(guid)
            if not loaded or guid ~= ALLY_GUID then return nil end
            return {
                stateData = { isOnline = true, isDND = false, isAFK = false, isConvertedLegacyFriend = false,
                    pinExpirationDate = NOW + 20 * 86400, friendRequestSentThisSession = false },
                characterData = { guid = guid, name = 'Jaina', fullName = 'Jaina Proudmoore', realmName = 'TestRealm',
                    level = 60, classID = 8, raceID = 1, sex = 3 },
                interactionData = { note = 'Brings water', interactions = { { type = 1, description = 'Party member',
                    timestamp = NOW - 2 * 86400, contextData = { locationName = 'The Deadmines' } } } },
            }
        end,
    }
    UNITS.ally = { guid = ALLY_GUID, player = true, class = 'WARRIOR', health = 3000, maxHealth = 3000 }
    UNIT_DATA.ally = { guid = ALLY_GUID }
    local ALLY = { 'Jaina', 'Level 60 Human Mage (Player)' }
    T:Apply()
    loaded = true -- the Social window's list showed
    Dispatch('RECENT_ALLIES_DATA_READY')
    Measure('Tooltip refresh: recent ally (pinned, with a note)', 300, function() hover('ally', ALLY) end)
    Measure('Tooltip refresh: player, not a recent ally', 300, function() hover('mouseover', PLAYER) end)
    Measure('Tooltip shown anew: hidden, then a recent ally', 300, function() blizzardHideTooltip(tip); hover('ally', ALLY) end)
    Measure('Recent ally updated, then their tooltip', 100, function()
        Dispatch('RECENT_ALLY_DATA_UPDATED', ALLY_GUID); hover('ally', ALLY)
    end)
    C_RecentAllies, GetServerTime = nil, serverTime
    T:Apply()
    Script(tip, 'OnTooltipCleared'); tip.unit = nil
end)

Section('Kills to Level', function()
    local ktlKey = HST:GetModule('KillsToLevel', true) and 'KillsToLevel' or 'XPTracker'
    local xpWas = X:IsEnabled()
    if ktlKey == 'XPTracker' then HST:SetFeatureEnabled('XPTracker', true) end
    HST:SetFeatureEnabled('Tooltip', false)
    Measure('Kills to Level alone: mob tooltip', 300, function() hover('npc', NPC) end)
    Measure('Kills to Level alone: player tooltip', 300, function() hover('mouseover', PLAYER) end)
    HST:SetFeatureEnabled('Tooltip', true)
    UNITS.target = UNITS.npc
    Measure('Kills to Level: kill XP message recorded', 300, function()
        Send(ktlKey, 'CHAT_MSG_COMBAT_XP_GAIN', Chat('Kobold Miner dies, you gain 120 experience.', ''))
    end)
    if ktlKey == 'XPTracker' and not xpWas then HST:SetFeatureEnabled('XPTracker', false) end
    Script(tip, 'OnTooltipCleared'); tip.unit = nil
end)

Section('Quest XP in Quest Log', function()
    if not HST:GetModule('QuestXP', true) then return end
    QUESTS_DISPLAYED = 20
    for i = 1, 20 do
        QUEST_TITLES[i] = '  [' .. (20 + i) .. '] Quest ' .. i
        local b = _G['QuestLogTitle' .. i] or CreateFrame('Button', 'QuestLogTitle' .. i)
        b.id = i
    end
    Measure('Quest log redraw (Era log): 20 titles', 100, function() QuestLog_Update() end)
    local buttons = {}
    for i = 1, 20 do buttons[i] = AddModernQuest(700 + i, 'Quest ' .. i, 1) end
    QuestLogQuests_Update()
    Measure('Quest log redraw (Forever log): 20 titles', 100, function() QuestLogQuests_Update() end)
    Measure('Quest log title hover: reward line', 300, function() QuestMapLogTitleButton_OnEnter(buttons[3]) end)
    tip:Hide()
    -- Off, its hook on the log's rows is still there: what a redraw costs then.
    local wasOn = mod('QuestXP'):IsEnabled()
    Enable({ 'QuestXP' }, false)
    Measure('Quest XP off: quest log redraw (Forever log): 20 titles', 100, function() QuestLogQuests_Update() end)
    Enable({ 'QuestXP' }, wasOn)
end)

Section('Quest Item Button', function()
    if not HST:GetModule('QuestItemButton', true) then return end -- a version without this tweak
    -- Two of the 20 quests have an item, the torch's quest the nearer; the torch is in your bags and your target in its
    -- range, and right for it. You have a target only in the target scenarios: with one, the range is also checked on a
    -- timer, measured on its own.
    local torch, rope = state.quests[5], state.quests[12]
    torch.item, torch.distance = { link = 'item:6001', icon = 'icon6001', range = 1 }, 900
    rope.item, rope.distance = { link = 'item:6002', icon = 'icon6002' }, 40000
    ITEM_COUNTS[6001], ITEM_COUNTS[6002] = 3, 1
    local bag = BAGS[1]
    BAGS[1] = { { 6002, 1 }, { 6001, 3 } }
    TARGET_RIGHT = true
    local target = UNITS.target
    UNITS.target = nil
    Enable({ 'QuestItemButton' }, true); AdvanceTime(1)
    Measure('Quest Item Button: quest log update, then the pick (20 quests, 2 with items)', 100, function()
        Send('QuestItemButton', 'QUEST_LOG_UPDATE'); AdvanceTime(0.3)
    end)
    Measure('Quest Item Button: item cooldown update', 300, function() Send('QuestItemButton', 'BAG_UPDATE_COOLDOWN') end)
    UNITS.target = target
    Measure('Quest Item Button: target changed (range and glow)', 300, function() Send('QuestItemButton', 'PLAYER_TARGET_CHANGED') end)
    Measure('Quest Item Button: range check with a target (every 0.2 s)', 300, function() AdvanceTime(0.2) end)
    UNITS.target = nil; Send('QuestItemButton', 'PLAYER_TARGET_CHANGED'); AdvanceTime(0.3)
    local function area(inside)
        QUEST_AREAS[712] = inside or nil
        Send('QuestItemButton', 'PLAYER_INSIDE_QUEST_BLOB_STATE_CHANGED', 712, inside); AdvanceTime(0.3)
    end
    Measure('Quest Item Button: into and out of a quest area (item swapped twice)', 50, function() area(true); area(false) end)
    state.combat = true
    Measure('Quest Item Button: into and out of a quest area in combat (swap waits)', 50, function() area(true); area(false) end)
    state.combat = false; Send('QuestItemButton', 'PLAYER_REGEN_ENABLED')
    -- Loot and other bag changes that leave the button's item as it was.
    Measure('Quest Item Button: bags changed, same item count', 300, function()
        Send('QuestItemButton', 'BAG_UPDATE_DELAYED'); AdvanceTime(0.3)
    end)
    Enable({ 'QuestItemButton' }, false)
    UNITS.target = target
    torch.item, torch.distance, rope.item, rope.distance, TARGET_RIGHT = nil, nil, nil, nil, nil
    ITEM_COUNTS[6001], ITEM_COUNTS[6002], BAGS[1] = nil, nil, bag
end)

Section('Gear Shift', function()
    if not HST:GetModule('GearShift', true) then return end -- a version without this tweak
    -- Two trinkets worn and a third in your bags; the bar shows the set button and both trinket slots. Trinket 1 has a
    -- queue: the one worn, then the one in the bag.
    local bag = BAGS[1]
    BAGS[1] = { { 9003, 1 } }
    WIELDED[13], WIELDED[14] = 9001, 9002
    INVENTORY_COOLDOWNS = {}
    C_Container.GetContainerItemCooldown = C_Container.GetContainerItemCooldown or function() return 0, 0, 1 end
    PickupInventoryItem = PickupInventoryItem or function() end
    IsAltKeyDown = IsAltKeyDown or function() return false end
    local G = mod('GearShift')
    Enable({ 'GearShift' }, true); AdvanceTime(1.5)
    Measure('Gear Shift: item cooldown update, bar shown', 300, function() Send('GearShift', 'BAG_UPDATE_COOLDOWN') end)
    Measure('Gear Shift: a trinket swapped (equipment event)', 100, function()
        Send('GearShift', 'PLAYER_EQUIPMENT_CHANGED', 13, false); AdvanceTime(0.3)
    end)
    G.db.char.queues[13] = { 9001, 9003 }
    G.db.char.queueOn[13] = true
    G:Watch()
    Measure('Gear Shift: item cooldown update with a queue, worn trinket ready', 100, function()
        Send('GearShift', 'BAG_UPDATE_COOLDOWN'); AdvanceTime(0.6)
    end)
    state.combat = true; Send('GearShift', 'PLAYER_REGEN_DISABLED')
    Measure('Gear Shift: item cooldown update with a queue, in combat', 300, function() Send('GearShift', 'BAG_UPDATE_COOLDOWN') end)
    state.combat = false; Send('GearShift', 'PLAYER_REGEN_ENABLED'); AdvanceTime(1)
    G.db.char.queues[13], G.db.char.queueOn[13] = nil, nil
    -- A trinket picked for eating or drinking: each aura change out of combat checks for the food and drink auras.
    G.db.char.situationItems.eating = { 9003 }
    G.db.char.situation = false
    G:Watch(); G:UpdateSituation()
    Measure('Gear Shift: an aura change, not eating (eating situation picked)', 300, function()
        Send('GearShift', 'UNIT_AURA', 'player')
    end)
    G.db.char.situationItems.eating = nil
    G:Watch()
    Enable({ 'GearShift' }, false)
    WIELDED[13], WIELDED[14], BAGS[1] = nil, nil, bag
end)

Section('Gear Upgrades', function()
    if not HST:GetModule('GearUpgrades', true) then return end -- a version without this tweak
    -- A breastplate in the bags against the one worn, read from their tooltip lines; a bag slot redraws its tooltip
    -- five times a second.
    ITEMS[9101] = { name = 'Lionheart Breastplate', equipLoc = 'INVTYPE_CHEST', tip = { 'Lionheart Breastplate',
        'Chest', '512 Armor', '+12 Strength', '+9 Agility', 'Equip: Improves your chance to hit by 1%.' } }
    ITEMS[9102] = { name = 'Old Breastplate', equipLoc = 'INVTYPE_CHEST', tip = { 'Old Breastplate', 'Chest',
        '400 Armor', '+10 Strength', 'Equip: Increases attack power by 20.' } }
    WIELDED[5] = 9102
    local U = mod('GearUpgrades')
    Enable({ 'GearUpgrades' }, true); AdvanceTime(0.1)
    local CHEST = { id = 9101, hyperlink = 'item:9101' }
    local function itemTip()
        local fill = POSTCALLS[Enum.TooltipDataType.Item]
        if fill then fill(tip, CHEST) end
    end
    Measure('Gear Upgrades: item tooltip, same item redrawn', 300, itemTip)
    Measure('Gear Upgrades: item tooltip after your gear changed', 100, function()
        Send('GearUpgrades', 'PLAYER_EQUIPMENT_CHANGED', 5, false); AdvanceTime(0.1); itemTip()
    end)
    U.db.profile.allScales = true
    Measure('Gear Upgrades: item tooltip, same item redrawn, every scale shown', 300, itemTip)
    U.db.profile.allScales = false
    Enable({ 'GearUpgrades' }, false)
    Measure('Gear Upgrades off: item tooltip (hook already installed)', 300, itemTip)
    WIELDED[5], ITEMS[9101], ITEMS[9102] = nil, nil, nil
    U.Stats('item:1') -- nothing
end)

Section('Quest Progress Sounds', function()
    if not HST:GetModule('QuestSounds', true) then return end -- a copy of the addon from before this tweak
    UIErrorsFrame = UIErrorsFrame or CreateFrame('MessageFrame', 'UIErrorsFrame', UIParent)
    Enable({ 'QuestSounds' }, true)
    -- A quest with two objectives, of the 20 in the log; progress comes as the game sends it.
    local quest, objectives = state.quests[3], { false, false }
    QUEST_OBJECTIVES[quest.questID] = objectives
    local function progress()
        Send('QuestSounds', 'QUEST_WATCH_UPDATE', quest.questID)
        Send('QuestSounds', 'UNIT_QUEST_LOG_CHANGED', 'player')
        Send('QuestSounds', 'QUEST_LOG_UPDATE')
    end
    Measure('Quest progress: a kill counted, nothing done (1 quest read)', 300, progress)
    Measure('Quest progress: an objective done, then undone (2 reads, 1 sound)', 100, function()
        objectives[1] = true; progress()
        objectives[1] = false; progress()
    end)
    Measure('Quest progress: quest ready, then not (2 reads, 1 sound and message)', 100, function()
        objectives[1], objectives[2], quest.complete = true, true, true; progress()
        objectives[1], objectives[2], quest.complete = false, false, nil; progress()
    end)
    Measure('Quest log changed, no quest named, none without objectives', 300, function()
        Send('QuestSounds', 'UNIT_QUEST_LOG_CHANGED', 'player')
    end)
    Measure('Quest log update, nothing progressed', 300, function() Send('QuestSounds', 'QUEST_LOG_UPDATE') end)
    local new = { questID = 790, title = 'A New Quest' }
    Measure('Quest accepted (noted without a sound), then abandoned', 100, function()
        state.quests[#state.quests + 1] = new
        Send('QuestSounds', 'QUEST_ACCEPTED', new.questID); Send('QuestSounds', 'QUEST_LOG_UPDATE')
        state.quests[#state.quests] = nil
        Send('QuestSounds', 'QUEST_REMOVED', new.questID, false)
    end)
    -- An escort: no objectives, done when the game says the log changed, without naming it.
    local escort = { questID = 791, title = 'The Defias Traitor' }
    QUEST_OBJECTIVES[escort.questID] = {}
    Measure('Escort quest: accepted, done (log change: sound and message), turned in', 100, function()
        state.quests[#state.quests + 1], escort.complete = escort, nil
        Send('QuestSounds', 'QUEST_ACCEPTED', escort.questID); Send('QuestSounds', 'QUEST_LOG_UPDATE')
        escort.complete = true
        Send('QuestSounds', 'UNIT_QUEST_LOG_CHANGED', 'player'); Send('QuestSounds', 'QUEST_LOG_UPDATE')
        state.quests[#state.quests] = nil
        Send('QuestSounds', 'QUEST_REMOVED', escort.questID, false)
    end)
    QUEST_OBJECTIVES[quest.questID], QUEST_OBJECTIVES[escort.questID], quest.complete = nil, nil, nil
    Enable({ 'QuestSounds' }, false)
end)

Section('Loot', function()
    local L = mod('LootWindow')
    state.cvars.autoLootDefault = '1'
    -- A corpse's loot, made once and put back each time, so the scenario itself allocates nothing.
    local corpse = {}
    for i = 1, 4 do corpse[i] = { name = 'Item ' .. i, quality = i % 3 + 1 } end
    local function loot(n, auto)
        LOOT.slots = corpse
        for i = 1, n do corpse[i].taken = false end
        Dispatch('LOOT_READY', auto); Dispatch('LOOT_OPENED', auto, false)
        for i = 1, n do LOOT.slots[i].taken = true; Dispatch('LOOT_SLOT_CLEARED', i) end
        Dispatch('LOOT_CLOSED'); AdvanceTime(2)
    end
    Measure('Auto loot a corpse: 4 items, listed', 50, function() loot(4, true) end)
    loot(4, true)
    -- The list's motion runs on the shared tween driver (the window has no OnUpdate of its own): a rendered frame runs
    -- whatever is moving.
    for _ = 1, 5 do RenderFrame(0.02) end
    Measure('Loot list shown, in place: one frame', 300, function() RenderFrame(FRAME) end)
    L.db.profile.ownedCount = true; L:Refresh()
    Measure('Loot owned counts: unchanged bag event', 300, function() Send('LootWindow', 'BAG_UPDATE_DELAYED') end)
    L.db.profile.ownedCount = false
    AdvanceTime(20); Seconds(1)
    if HST:GetModule('FastLoot', true) then
        HST:SetFeatureEnabled('LootWindow', false)
        Measure('Fast Loot alone: auto loot a corpse (4 items)', 50, function() loot(4, true) end)
        HST:SetFeatureEnabled('LootWindow', true); HST:SetFeatureEnabled('FastLoot', false)
        Measure('Loot Window alone: auto loot a corpse (4 items)', 50, function() loot(4, true); AdvanceTime(20) end)
        state.cvars.autoLootDefault = '0'
        Measure('Loot Window: loot opened by hand, 4 items taken', 50, function() loot(4, false) end)
        state.cvars.autoLootDefault = '1'
        HST:SetFeatureEnabled('FastLoot', true)
    else
        L.db.profile.window = false; L:SetWindow(false)
        Measure('Fast Loot alone: auto loot a corpse (4 items)', 50, function() loot(4, true) end)
        L.db.profile.window = true; L:SetWindow(true)
        L.db.profile.fastLoot = false; L.Fast:SetActive(false)
        Measure('Loot Window alone: auto loot a corpse (4 items)', 50, function() loot(4, true); AdvanceTime(20) end)
        state.cvars.autoLootDefault = '0'
        Measure('Loot Window: loot opened by hand, 4 items taken', 50, function() loot(4, false) end)
        state.cvars.autoLootDefault = '1'
        L.db.profile.fastLoot = true; L.Fast:SetActive(true)
    end
    AdvanceTime(20); Seconds(1)
end)

Section('Consumable Macros', function()
    ITEMS = { [4540] = { name = 'Tough Hunk of Bread', level = 1, ilvl = 5, spell = 'Food' }, [159] = { name = 'Refreshing Spring Water', level = 1, ilvl = 5, spell = 'Drink' },
        [8545] = { name = 'Heavy Mageweave Bandage', level = 0, ilvl = 46, spell = 'First Aid' }, [929] = { name = 'Healing Potion', level = 12, ilvl = 22, spell = 'Healing Potion' },
        [3827] = { name = 'Mana Potion', level = 22, ilvl = 32, spell = 'Restore Mana' }, [2589] = { name = 'Linen Cloth', level = 0, ilvl = 5, class = 7 },
        [4541] = { name = 'Freshly Baked Bread', level = 5, ilvl = 15, spell = 'Food' } }
    BAGS[0] = { { 4540, 10 }, { 159, 20 }, { 8545, 10 }, { 929, 3 }, { 3827, 4 } }
    for i = 6, 16 do BAGS[0][i] = { 2589, 20 } end
    Send('ConsumableMacros', 'BAG_UPDATE_DELAYED'); AdvanceTime(1)
    Measure('Bags changed, same picks: rescan + macro check', 100, function()
        Send('ConsumableMacros', 'BAG_UPDATE_DELAYED'); AdvanceTime(0.3)
    end)
    local bread, cloth = { 4541, 5 }, BAGS[0][6]
    Measure('Bags changed, better food: rescan + macro rewrite', 100, function()
        BAGS[0][6] = BAGS[0][6] == cloth and bread or cloth
        Send('ConsumableMacros', 'BAG_UPDATE_DELAYED'); AdvanceTime(0.3)
    end)
    state.combat = true
    Measure('Bags changed in combat: noted for later', 300, function() Send('ConsumableMacros', 'BAG_UPDATE_DELAYED') end)
    state.combat = false; Send('ConsumableMacros', 'PLAYER_REGEN_ENABLED'); AdvanceTime(1)
end)

-- A hunter with a pet out and a sword and a mace: Feed Pet and both weapon macros are kept too. An addon without them
-- (an older base) stops here, before changing anything, and these scenarios are compared as new.
Section('Consumable Macros: hunter with a pet and two weapons', function()
    local C = mod('ConsumableMacros')
    assert(C.Hands and C.Pet, 'this version has no Feed Pet or weapon macros')
    local function restart() HST:SetFeatureEnabled('ConsumableMacros', false); HST:SetFeatureEnabled('ConsumableMacros', true) end
    UNITS.player.class, C.playerClass, UNITS.pet = 'HUNTER', nil, { level = 30, hunter = true, happiness = 3 }
    ITEMS[2672] = { name = 'Stringy Wolf Meat', level = 0, ilvl = 5, class = 7, sub = 8 }
    ITEMS[3731] = { name = 'Lion Meat', level = 0, ilvl = 23, class = 7, sub = 8 }
    ITEMS[3771] = { name = 'Wild Hog Shank', level = 25, ilvl = 35, spell = 'Food' }
    ITEMS[7964] = { name = 'Solid Sharpening Stone', level = 25, ilvl = 35, class = 7, spell = 'Sharpen Blade IV', spellID = 9900 }
    ITEMS[7965] = { name = 'Solid Weightstone', level = 25, ilvl = 35, class = 7, spell = 'Enhance Blunt Weapon IV', spellID = 9903 }
    ITEMS[1482], ITEMS[1483] = { name = 'Shadowfang', class = 2, sub = 7 }, { name = 'Mace', class = 2, sub = 4 }
    PET_EATS[2672], PET_EATS[3731], PET_EATS[3771] = true, true, true
    WIELDED[16], WIELDED[17] = 1482, 1483
    local bags = BAGS[0]
    BAGS[0] = { { 4540, 10 }, { 159, 20 }, { 8545, 10 }, { 929, 3 }, { 3827, 4 }, { 2672, 10 }, { 3731, 5 }, { 3771, 6 },
        { 7964, 4 }, { 7965, 4 } }
    for i = 11, 16 do BAGS[0][i] = { 2589, 20 } end
    wipe(C.items); restart(); AdvanceTime(1)
    Measure('Hunter: bags changed, same picks (Feed Pet, two weapons)', 100, function()
        Send('ConsumableMacros', 'BAG_UPDATE_DELAYED'); AdvanceTime(0.3)
    end)
    Measure('Hunter: pet called, what it eats asked again', 100, function()
        Send('ConsumableMacros', 'UNIT_PET', 'player'); AdvanceTime(0.3)
    end)
    Measure('Weapon swapped: weapons read again, macro check', 100, function()
        Send('ConsumableMacros', 'PLAYER_EQUIPMENT_CHANGED', 16, true); AdvanceTime(0.3)
    end)
    Measure('Gear swapped (not a weapon): ignored', 300, function() Send('ConsumableMacros', 'PLAYER_EQUIPMENT_CHANGED', 5, true) end)
    Measure('Pet happiness update, unchanged', 300, function() Send('ConsumableMacros', 'UNIT_HAPPINESS', 'pet') end)
    -- Back to the warrior with no pet or weapons the other scenarios have.
    UNITS.player.class, C.playerClass, UNITS.pet = 'WARRIOR', nil, nil
    WIELDED[16], WIELDED[17], BAGS[0] = nil, nil, bags
    wipe(C.items); restart(); AdvanceTime(1)
end)

Section('Upgrade Spell Ranks', function()
    local R = mod('SpellRanks')
    BOOK = {}
    for i = 1, 30 do BOOK[i] = { id = 1000 + i, name = 'Spell ' .. i, sub = 'Rank 1' } end
    for slot = 1, 30 do ACTIONS[slot] = { 'spell', 1000 + slot } end
    for slot = 31, 60 do ACTIONS[slot] = { 'item', 4540 } end
    Send('SpellRanks', 'SPELLS_CHANGED'); R:OnListen()
    Measure('Spell Ranks: spellbook update, nothing learned', 300, function() Send('SpellRanks', 'SPELLS_CHANGED') end)
    Measure('Spell Ranks: cursor change, nothing waiting', 300, function() Send('SpellRanks', 'CURSOR_CHANGED', false, 1, 0, 0) end)
    local rank = 1
    Measure('Spell Ranks: new rank learned, 180 buttons checked', 20, function()
        rank = rank + 1
        local id = 5000 + rank
        BOOK[#BOOK + 1] = { id = id, name = 'Spell 3', sub = 'Rank ' .. rank }
        Send('SpellRanks', 'LEARNED_SPELL_IN_SKILL_LINE', id, 1, false)
        Send('SpellRanks', 'SPELLS_CHANGED')
        AdvanceTime(0.2)
    end)
    local new = 0
    Measure('Spell Ranks: new spell learned, put on an empty button', 20, function()
        new = new + 1
        local id = 7000 + new
        ACTIONS[12] = nil
        BOOK[#BOOK + 1] = { id = id, name = 'New Spell ' .. new, sub = '' }
        Send('SpellRanks', 'LEARNED_SPELL_IN_SKILL_LINE', id, 1, false)
        Send('SpellRanks', 'SPELLS_CHANGED')
        AdvanceTime(0.2)
    end)
end)

Section('Mail Expiry & Alt List', function()
    local M = mod('MailHelper')
    for i = 1, 50 do INBOX[i] = { i % 3 == 0 and 100 or 0, i % 2, 3 + i % 27 } end
    Measure('Mailbox opened: inbox read (50 mails), closed', 100, function()
        Send('MailHelper', 'MAIL_SHOW'); Send('MailHelper', 'MAIL_INBOX_UPDATE'); Send('MailHelper', 'MAIL_CLOSED')
    end)
    Send('MailHelper', 'MAIL_SHOW')
    Measure('Mailbox open: inbox update (50 mails)', 300, function() Send('MailHelper', 'MAIL_INBOX_UPDATE') end)
    -- Open All: an update for each letter taken, then the one read that follows them.
    Measure('Mailbox open: 20 inbox updates in a row, and the moment after (50 mails)', 100, function()
        for _ = 1, 20 do Send('MailHelper', 'MAIL_INBOX_UPDATE') end
        AdvanceTime(0.4)
    end)
    local n = 0
    Measure('Mail sent: recipient remembered', 100, function()
        n = n % 30 + 1
        SendMail('Friend' .. n); Send('MailHelper', 'MAIL_SEND_SUCCESS')
    end)
    if M.button then Measure('Mail: character list menu opened', 100, function() Script(M.button, 'OnClick', 'LeftButton') end) end
    Send('MailHelper', 'MAIL_CLOSED')
end)

Section('Guild Message Popup', function()
    local G = mod('GuildMOTD')
    local messages, n = {}, 0
    for i = 1, 60 do messages[i] = 'Raid tonight, bring flasks! ' .. i end
    Measure('Guild message popup: new message shown', 50, function()
        n = n + 1; Send('GuildMOTD', 'GUILD_MOTD', messages[n])
    end)
    Measure('Guild message popup: one frame while shown', 300, function() Script(G.popup, 'OnUpdate', FRAME) end)
    G.popup:Hide()
end)

Section('Chat Spam Filter (one guild muted)', function()
    local F = mod('ChatFilter')
    Enable({ 'ChatFilter' }, true)
    F.db.profile.mutedGuilds = 'Horde Guard'
    F:Apply()
    UNITS.nameplate2 = { guid = 'Player-3', player = true, class = 'ROGUE', health = 100, maxHealth = 100, guild = 'Horde Guard' }
    local line = 1000
    -- A public channel message (zone channel 2), a new line each time, from sender with this GUID.
    local function channel(text, guid)
        line = line + 1
        return F.Filter(nil, 'CHAT_MSG_CHANNEL', text, 'Grunt-TestRealm', '', '', '', '', 2, 0, '', 0, line, guid)
    end
    Measure('Muted guild: a nameplate learned', 300, function()
        CallIn(F.learner.scripts.OnEvent, F.learner, 'NAME_PLATE_UNIT_ADDED', 'nameplate2')
    end)
    Measure('Muted guild: mouseover learned (not a member)', 300, function()
        CallIn(F.learner.scripts.OnEvent, F.learner, 'UPDATE_MOUSEOVER_UNIT')
    end)
    for i = 1, 4 do UNITS['party' .. i] = { guid = 'Player-' .. (10 + i), player = true, class = 'MAGE', health = 100, maxHealth = 100, guild = i % 2 == 0 and 'Horde Guard' or 'Other' } end
    state.groupSize = 5
    Measure('Muted guild: group roster update (party of 5)', 300, function()
        CallIn(F.learner.scripts.OnEvent, F.learner, 'GROUP_ROSTER_UPDATE')
    end)
    -- A /who answer of 50 players, half of them in the muted guild.
    local who = {}
    for i = 1, 50 do who[i] = { fullName = 'Peon' .. i, fullGuildName = i % 2 == 0 and 'Horde Guard' or '', level = 30 } end
    C_FriendList.GetNumWhoResults = function() return #who, #who end
    C_FriendList.GetWhoInfo = function(i) return who[i] end
    Measure('Muted guild: /who answer (50 players)', 100, function()
        CallIn(F.learner.scripts.OnEvent, F.learner, 'WHO_LIST_UPDATE')
    end)
    Measure('Chat filter: channel message, nobody known', 300, function() channel('LFM Deadmines', 'Player-9') end)
    Measure('Chat filter: channel message, muted guild member', 300, function() channel('LFM Deadmines', 'Player-3') end)
    Measure('Chat filter: channel message, member known from /who', 300, function()
        line = line + 1
        F.Filter(nil, 'CHAT_MSG_CHANNEL', 'LFM Deadmines', 'Peon2-TestRealm', '', '', '', '', 2, 0, '', 0, line, 'Player-99')
    end)
    Measure('Chat filter: channel message naming a muted <Guild>', 300, function()
        channel('<Horde Guard> is a fine guild', 'Player-9')
    end)
    F.db.profile.mutedGuilds = ''
    -- Every list off and no guild muted: what the game's filter list still runs of this tweak for a channel message.
    local lists = { 'gold', 'boosting', 'recruitment', 'custom' }
    for _, key in ipairs(lists) do F.db.profile[key] = false end
    F:Apply()
    Measure('Chat filter: channel message, every list off', 300, function()
        line = line + 1
        for _, filter in ipairs(CHAT_FILTERS.CHAT_MSG_CHANNEL or {}) do
            if filter == F.Filter then
                filter(nil, 'CHAT_MSG_CHANNEL', 'LFM Deadmines', 'Grunt-TestRealm', '', '', '', '', 2, 0, '', 0, line, 'Player-9')
            end
        end
    end)
    for _, key in ipairs(lists) do F.db.profile[key] = true end
    F:Apply()
    Enable({ 'ChatFilter' }, false)
    UNITS.nameplate2, state.groupSize = nil, nil
    for i = 1, 4 do UNITS['party' .. i] = nil end
end)

Section('Auto-Invite Customers (portals and enchanting offered)', function()
    if not HST:GetModule('AutoInvite', true) then return end
    local F = mod('AutoInvite')
    Enable({ 'AutoInvite' }, true)
    F.db.profile.portals, F.db.profile.enchanting = true, true
    F:Apply()
    local n = 0
    -- A public channel message (zone channel 2) from a new sender each time.
    local function channel(text)
        n = n + 1
        CallIn(F.events.scripts.OnEvent, F.events, 'CHAT_MSG_CHANNEL', text, 'Buyer' .. n .. '-TestRealm', '', '', '', '',
            2, 0, '', 0, n, 'Player-' .. (100 + n))
    end
    Measure('Channel message, nothing asked for', 300, function() channel('WTS Linen Cloth 20x, pst') end)
    Measure('Channel message, an offer (ignored)', 300, function() channel('WTS +4 stats chest enchant, LFW') end)
    Measure('Channel message, asks: invite and whisper', 300, function() channel('LF enchanter for +4 stats chest') end)
    F.db.profile.portals, F.db.profile.enchanting = false, false
    Enable({ 'AutoInvite' }, false)
end)

Section('Level-Up Screenshot', function()
    Measure('Level up: screenshot after the banner wait', 50, function()
        Send('LevelUpScreenshot', 'PLAYER_LEVEL_UP', 30, 0, 0, 0, 0, 0, 0, 0, 0); AdvanceTime(6)
    end)
end)

Section('Campfire Helper', function()
    -- On a whole second, so its once-a-second countdown ticks land the same way whatever ran before.
    AdvanceTime(math.ceil(GetTime()) - GetTime())
    local UPDATED, ADDED = { updatedAuraInstanceIDs = { 7 } }, { addedAuras = { { auraInstanceID = 7, spellId = 774 } } }
    local LOST = { removedAuraInstanceIDs = { 103 } }
    -- A camp aura gained or lost, as the game names it.
    local function Gained(aura) Send('CampfireHelper', 'UNIT_AURA', 'player', { addedAuras = { aura } }) end
    local function Lost(...) Send('CampfireHelper', 'UNIT_AURA', 'player', { removedAuraInstanceIDs = { ... } }) end
    Measure('Campfire Helper: aura refreshed, none gained or lost', 300, function() Send('CampfireHelper', 'UNIT_AURA', 'player', UPDATED) end)
    Measure('Campfire Helper: aura gained, not a camp one', 300, function() Send('CampfireHelper', 'UNIT_AURA', 'player', ADDED) end)
    Measure('Campfire Helper: a spell cast, not a campfire', 300, function()
        Send('CampfireHelper', 'UNIT_SPELLCAST_SUCCEEDED', 'player', 'Cast-1', 78, 0)
    end)
    Measure('Campfire Helper: aura changes in combat', 300, function()
        state.combat = true; Send('CampfireHelper', 'UNIT_AURA', 'player', ADDED); state.combat = false
    end)
    -- Camp buffs with three camp object buffs, one lost early, then all gone.
    local benefits = { auraInstanceID = 100, spellId = 1229741, name = 'Camp Benefits', duration = 3600 }
    local buffs = {}
    for i = 1, 3 do buffs[i] = { auraInstanceID = 100 + i, spellId = 1300000 + i, name = 'Camp Buff ' .. i, duration = 3600 } end
    Measure('Campfire Helper: camp buffs land (+1 s), one ends early, all end', 20, function()
        local ends = GetTime() + 3600
        benefits.expirationTime = ends
        PLAYER_AURAS[1229741], PLAYER_BUFFS[1] = benefits, benefits
        for i = 1, 3 do buffs[i].expirationTime = ends; PLAYER_BUFFS[i + 1] = buffs[i] end
        Gained(benefits); AdvanceTime(1)
        PLAYER_BUFFS[4] = nil
        Send('CampfireHelper', 'UNIT_AURA', 'player', LOST)
        PLAYER_AURAS[1229741] = nil; wipe(PLAYER_BUFFS)
        Lost(benefits.auraInstanceID, 101, 102)
        benefits.auraInstanceID = benefits.auraInstanceID + 10
    end)
    -- Near a campfire, sitting the minute out (the campfire's text changes every second), then walking away.
    local nearby = { auraInstanceID = 200, spellId = 1283391, name = 'Campfire Nearby', duration = 0, expirationTime = 0 }
    local welcome = { auraInstanceID = 300, spellId = 1289723, name = 'Welcoming Campfire', duration = 60 }
    Measure('Campfire Helper: near a fire, sit a minute (+60 s), walk away', 10, function()
        PLAYER_AURAS[1283391] = nearby
        Gained(nearby)
        welcome.expirationTime = GetTime() + 60
        PLAYER_AURAS[1289723] = welcome
        Gained(welcome); AdvanceTime(60)
        PLAYER_AURAS[1289723], PLAYER_AURAS[1283391] = nil, nil
        Lost(welcome.auraInstanceID, nearby.auraInstanceID)
        nearby.auraInstanceID, welcome.auraInstanceID = nearby.auraInstanceID + 1, welcome.auraInstanceID + 1
    end)
    Measure('Campfire Helper: campfire lit (+0.2 s)', 20, function()
        mod('CampfireHelper').litAt = nil
        Send('CampfireHelper', 'UNIT_SPELLCAST_SUCCEEDED', 'player', 'Cast-2', 1229736, 0); AdvanceTime(0.2)
    end)
    -- Off, and its timers run out, so none of them fire in the scenarios after this one.
    HST:SetFeatureEnabled('CampfireHelper', false)
    AdvanceTime(3700)
end)

Section('Battleground Alerts', function()
    local B, queue = mod('BattlegroundAlerts'), { status = 'queued', map = 'Warsong Gulch' }
    BATTLEFIELDS[1] = queue
    local function status() Send('BattlegroundAlerts', 'UPDATE_BATTLEFIELD_STATUS', 1) end
    Measure('Battleground queue update, no invite', 300, status)
    PVPReadyDialog:Show()
    Measure('Battleground invite: popped, then entered', 100, function()
        queue.status, queue.expires = 'confirm', state.time + 80; status()
        queue.status = 'active'; status()
    end)
    -- An invite's last 25 seconds: the countdown ticking, with both reminders, until it's gone.
    Measure('Battleground invite: last 25 seconds, two reminders', 20, function()
        queue.status, queue.expires = 'confirm', state.time + 25; status()
        AdvanceTime(25)
        queue.status = 'queued'; status()
    end)
    queue.status, queue.expires = 'confirm', state.time + 100000; status()
    Measure('Battleground invite up: one-second tick', 300, function() AdvanceTime(1) end)
    queue.status = 'active'; status()
    PVPReadyDialog:Hide()
    state.instanceType, B.db.profile.gatesWarning = 'pvp', true
    Measure('Battleground gates: countdown, warning and opening', 50, function()
        Send('BattlegroundAlerts', 'START_TIMER', 0, 60, 120); AdvanceTime(60)
    end)
    local reward = { currencyType = 1792, quantityChanged = 214 }
    Measure('Battleground over: result line with honor', 50, function()
        Send('BattlegroundAlerts', 'PVP_MATCH_COMPLETE', 1, 1122)
        Send('BattlegroundAlerts', 'POST_MATCH_CURRENCY_REWARD_UPDATE', reward)
        AdvanceTime(2)
    end)
    state.instanceType, B.db.profile.gatesWarning, BATTLEFIELDS[1] = 'none', false, nil
end)

Section('Interface', function()
    if HST:GetModule('QuestSparkle', true) then
        Measure('Quest Item Sparkle: loading screen check', 300, function() Send('QuestSparkle', 'PLAYER_ENTERING_WORLD', false, false) end)
    end
    if HST:GetModule('HideGhostEffect', true) then
        Measure('Hide Ghost Effect: loading screen check', 300, function() Send('HideGhostEffect', 'PLAYER_ENTERING_WORLD', false, false) end)
    end
    local button = HastesSuperTweaksMinimapButton
    Measure('Minimap button: hover tooltip', 100, function() Script(button, 'OnEnter'); Script(button, 'OnLeave') end)
    Script(button, 'OnDragStart')
    Measure('Minimap button: dragged, one frame', 300, function() Script(button, 'OnUpdate', FRAME) end)
    Script(button, 'OnDragStop')
end)

Section('Quest Marks & Rare Alerts', function()
    local N = mod('NameplateMarkers')
    -- Eight nameplates as the game's: the unit's token, and a unit frame with the name above the health bar. Three are
    -- mobs of one kind (NPC ID 6) a quest of yours needs, the rest each of their own kind. The game lists the nameplates
    -- showing in a new table each time it's asked.
    local plates = {}
    for i = 1, 8 do
        local token = 'nameplate' .. i
        local plate = CreateFrame('Frame', 'NamePlate' .. i, WorldFrame)
        plate.unitToken = token
        local game = CreateFrame('Frame', nil, plate)
        game.name, game.healthBar = game:CreateFontString(), CreateFrame('StatusBar', nil, game)
        plate.UnitFrame = game
        local guid = 'Creature-0-4372-0-12-' .. (i <= 3 and 6 or 40 + i) .. '-00002A' .. i
        PLATES[token], UNITS[token], plates[i] = plate, { guid = guid, quest = i <= 3 }, plate
    end
    local listPlates = C_NamePlate.GetNamePlates
    C_NamePlate.GetNamePlates = function()
        local list = {}
        for i = 1, #plates do list[i] = plates[i] end
        return list
    end
    -- A nameplate showing (its markers are placed a frame later), and going.
    local function show(unit) Send('NameplateMarkers', 'NAME_PLATE_UNIT_ADDED', unit); AdvanceTime(0) end
    local function gone(unit) Send('NameplateMarkers', 'NAME_PLATE_UNIT_REMOVED', unit) end
    for i = 1, 8 do show('nameplate' .. i) end
    Measure('Nameplate shown and gone: a mob no quest needs', 300, function() gone('nameplate8'); show('nameplate8') end)
    Measure('Nameplate shown and gone: a quest mob, marked', 300, function() gone('nameplate1'); show('nameplate1') end)
    local third = UNITS.nameplate3
    Measure('Quest progress: 8 nameplates checked again, a mark taken off or back', 100, function()
        third.quest = not third.quest
        Send('NameplateMarkers', 'QUEST_WATCH_UPDATE', 701); Send('NameplateMarkers', 'QUEST_LOG_UPDATE')
    end)
    third.quest = true
    -- A client without the quest log's answer reads the unit's tooltip data instead.
    N.questSource = 'tooltip'
    Measure('Nameplate shown and gone, tooltip data: a mob no quest needs', 300, function() gone('nameplate8'); show('nameplate8') end)
    Measure('Nameplate shown and gone, tooltip data: a quest mob, marked', 300, function() gone('nameplate1'); show('nameplate1') end)
    N.questSource = 'game'
    for i = 1, 8 do gone('nameplate' .. i); PLATES['nameplate' .. i], UNITS['nameplate' .. i] = nil, nil end
    C_NamePlate.GetNamePlates = listPlates
end)

-- Enemy Alerter out in the world: nameplates showing and going, spell casts, an enemy turning to you, and its tick.
Section('Enemy Alerter', function()
    if not HST:GetModule('EnemyAlerter', true) then return end -- a copy of the addon from before this tweak
    local E = mod('EnemyAlerter')
    local faction = UnitFactionGroup
    UnitFactionGroup = function(unit) local u = UNITS[unit]; return u and u.faction or 'Alliance' end
    Enable({ 'EnemyAlerter' }, true)
    UNITS.nameplate1 = { guid = 'Creature-0-4372-0-12-40-00002A1', player = false }
    UNITS.nameplate2 = { guid = 'Player-4372-00ABCDEF', player = true, class = 'ROGUE', faction = 'Horde', name = 'Zulrokh' }
    UNITS.nameplate3 = { guid = 'Player-4372-00ABCDF0', player = true, class = 'MAGE', name = 'Jaina' }
    local function show(unit) Send('EnemyAlerter', 'NAME_PLATE_UNIT_ADDED', unit) end
    local function gone(unit) Send('EnemyAlerter', 'NAME_PLATE_UNIT_REMOVED', unit) end
    show('nameplate2')
    Measure('Enemy Alerter: nameplate of a mob', 300, function() show('nameplate1') end)
    Measure('Enemy Alerter: nameplate of a player of your faction', 300, function() show('nameplate3') end)
    Measure('Enemy Alerter: nameplate of a listed enemy, gone and shown', 300, function() gone('nameplate2'); show('nameplate2') end)
    Measure('Enemy Alerter: a listed enemy changes target', 300, function() Send('EnemyAlerter', 'UNIT_TARGET', 'nameplate2') end)
    if E.db.profile.stealth ~= nil then
        Measure("Enemy Alerter: a spell cast by a unit that isn't a listed enemy", 300, function()
            Send('EnemyAlerter', 'UNIT_SPELLCAST_SUCCEEDED', 'player', 'Cast-3-0-0-0-78-0', 78)
        end)
        Measure('Enemy Alerter: a spell cast by a listed enemy', 300, function()
            Send('EnemyAlerter', 'UNIT_SPELLCAST_SUCCEEDED', 'nameplate2', 'Cast-3-0-0-0-78-1', 78)
        end)
    end
    Measure('Enemy Alerter: its tick, one enemy listed', 300, function() E:Tick() end)
    -- Taken off the list before each run, so each lists and announces them again.
    Measure('Enemy Alerter: nameplate of a new enemy', 100, function()
        gone('nameplate2')
        E:Clear()
        show('nameplate2')
    end)
    E:Reset()
    Enable({ 'EnemyAlerter' }, false)
    UnitFactionGroup = faction
    UNITS.nameplate1, UNITS.nameplate2, UNITS.nameplate3 = nil, nil, nil
end)

-- Better World Refresh with a refresh waiting ten minutes: its one-second tick reads the time left and, refreshing by
-- itself, checks whether it's safe; out of combat it counts down a 5-second notice, refreshes and is done.
Section('Better World Refresh', function()
    local W = mod('WorldRefresh')
    W.db.profile.autoRefresh = 'safe'
    HST:SetFeatureEnabled('WorldRefresh', true)
    state.evictionWait = 600
    Send('WorldRefresh', 'SHARD_TRANSFER_IMMINENT')
    state.combat = true
    Measure('World refresh: one-second tick, waiting out a fight', 100, function() AdvanceTime(1) end)
    state.combat = false
    W.db.profile.autoRefresh = 'off'
    Measure('World refresh: one-second tick, counting down', 100, function() AdvanceTime(1) end)
    W.db.profile.autoRefresh = 'safe'
    Measure('World refresh: notice to done (alerts, 5 s notice, refresh)', 50, function()
        Send('WorldRefresh', 'SHARD_TRANSFER_IMMINENT'); AdvanceTime(6); Send('WorldRefresh', 'SHARD_TRANSFER')
    end)
    state.evictionWait = 0
    HST:SetFeatureEnabled('WorldRefresh', false)
end)

-- Aura Sounds does its work when its sounds change: a warrior's Battle Shout preset, its 7 ranks handed to the game
-- and taken back. While you play the game plays them; nothing runs in the addon.
Section('Aura Sounds', function()
    local standalone = HST:GetModule('AuraSounds', true)
    local auraSounds = standalone or mod('AuraReminders').Sounds
    local function setSounds(on)
        if standalone then
            HST:SetFeatureEnabled('AuraSounds', on)
        else
            local R = mod('AuraReminders')
            R.db.profile.sounds.enabled = on
            HST:SetFeatureEnabled('AuraReminders', on)
        end
    end
    local function sendSwing(event, ...)
        if standalone then return Send('AuraSounds', event, ...) end
        local f = auraSounds.events
        if f and f.events[event] and f.scripts.OnEvent then CallIn(f.scripts.OnEvent, f, event, ...) end
    end
    Measure('Aura Sounds: turned on, then off', 20, function()
        setSounds(true); setSounds(false)
    end)
    setSounds(true)
    Measure('Aura Sounds: settings changed in combat, applied as it ends', 20, function()
        state.combat = true; auraSounds:Sync(); state.combat = false
        sendSwing('PLAYER_REGEN_ENABLED'); AdvanceTime(0.1)
    end)
    setSounds(false)
    -- Extra attacks: a 2.6-second weapon, swings come round in time, and one in five has an extra attack right after it.
    auraSounds.db.profile.extraAttack = true
    setSounds(true)
    Measure('Windfury Sound: a main-hand swing', 300, function()
        AdvanceTime(2.6); sendSwing('PLAYER_SWING', 2.6, 0)
    end)
    Measure('Windfury Sound: an off-hand swing', 300, function()
        AdvanceTime(1.3); sendSwing('PLAYER_SWING', 2.6, 1)
    end)
    Measure('Windfury Sound: a swing and an extra attack (sound)', 100, function()
        AdvanceTime(2.6); sendSwing('PLAYER_SWING', 2.6, 0)
        AdvanceTime(0.1); sendSwing('PLAYER_SWING', 2.6, 0)
    end)
    setSounds(false)
    auraSounds.db.profile.extraAttack = false
end)

-- Mute Custom Sounds mutes and unmutes as it's turned on and off: its mount and transport sounds.
Section('Mute Custom Sounds', function()
    local muteCustom = mod('MuteCustomSounds')
    muteCustom.db.profile.mounts = true
    Measure('Mute Mount Sounds: turned on, then off', 20, function()
        HST:SetFeatureEnabled('MuteCustomSounds', true); HST:SetFeatureEnabled('MuteCustomSounds', false)
    end)
    muteCustom.db.profile.mounts = false
end)

-- Death Recap records every hit and heal on you (UNIT_COMBAT, on a frame of its own) and looks at every combat text
-- event. Not in older copies of the addon.
Section('Death Recap', function()
    if not HST:GetModule('DeathRecap', true) then return end
    Only({ 'DeathRecap' })
    -- Warmed past the ring's 48 slots, which are made as they're first needed.
    Measure('Death Recap: a hit taken', 300, function() Dispatch('UNIT_COMBAT', 'player', 'WOUND', '', 120, 1) end, 48)
    Measure('Death Recap: a crit heal taken', 300, function() Dispatch('UNIT_COMBAT', 'player', 'HEAL', 'CRITICAL', 250, 2) end)
    Measure('Death Recap: a miss (not recorded)', 300, function() Dispatch('UNIT_COMBAT', 'player', 'DODGE', '', 0, 1) end)
    Measure('Death Recap: a combat text event', 300, function() Send('DeathRecap', 'COMBAT_TEXT_UPDATE', 'DAMAGE') end)
    COMBAT_TEXT_INFO[1], COMBAT_TEXT_INFO[2] = 'Thrall', 500
    Measure('Death Recap: a combat text crit heal', 300, function() Send('DeathRecap', 'COMBAT_TEXT_UPDATE', 'HEAL_CRIT') end)
    COMBAT_TEXT_INFO[1], COMBAT_TEXT_INFO[2] = nil, nil
    Only()
end)

-- Better Cursor follows the cursor every frame while a ring shows, and reads the global cooldown on every cooldown
-- update. Not in older copies of the addon.
Section('Better Cursor', function()
    if not HST:GetModule('BetterCursor', true) then return end
    Only({ 'BetterCursor' })
    local readCooldown, cursor, x = C_Spell.GetSpellCooldown, GetCursorPosition, 0
    local gcd = { startTime = 0, duration = 0 }
    C_Spell.GetSpellCooldown = function() return gcd end
    Measure('Better Cursor: a cooldown update, no GCD', 300, function() Dispatch('SPELL_UPDATE_COOLDOWN') end)
    Measure('Better Cursor: a GCD starts, then ends', 300, function()
        gcd.startTime, gcd.duration = state.time, 1.5; Dispatch('SPELL_UPDATE_COOLDOWN')
        gcd.startTime, gcd.duration = 0, 0; Dispatch('SPELL_UPDATE_COOLDOWN')
    end)
    gcd.startTime, gcd.duration = state.time, 1.5; Dispatch('SPELL_UPDATE_COOLDOWN')
    Measure('Better Cursor: a cooldown update during the GCD', 300, function() Dispatch('SPELL_UPDATE_COOLDOWN') end)
    Measure('Better Cursor: a frame with the GCD ring, cursor still', 300, function() RenderFrame(FRAME) end)
    GetCursorPosition = function() x = x + 1; return x, 300 end
    Measure('Better Cursor: a frame with the GCD ring, cursor moving', 300, function() RenderFrame(FRAME) end)
    C_Spell.GetSpellCooldown, GetCursorPosition = readCooldown, cursor
    Only()
end)

-- Flight Timer: losing control is also every stun and fear, so the check for a taxi runs all through a fight; while
-- flying, a route being learned and a timed one count down. Not in older copies of the addon.
Section('Flight Timer', function()
    if not HST:GetModule('FlightTimer', true) then return end
    Only({ 'FlightTimer' })
    Measure('Flight Timer: stunned (not flying), then the taxi check', 300, function()
        Send('FlightTimer', 'PLAYER_CONTROL_LOST'); AdvanceTime(0.2)
        Send('FlightTimer', 'PLAYER_CONTROL_GAINED')
    end)
    local onTaxi = UnitOnTaxi
    UnitOnTaxi = function() return true end
    Send('FlightTimer', 'PLAYER_CONTROL_LOST'); AdvanceTime(0.2)
    Measure('Flight Timer: a frame while flying', 300, function() RenderFrame(FRAME) end)
    Measure('Flight Timer: one second of flight (64 fps)', 50, function() Seconds(1) end)
    mod('FlightTimer'):StartFlight('Stormwind, Elwynn', 'Ironforge, Dun Morogh', 600)
    Measure('Flight Timer: one second of a timed flight (64 fps)', 50, function() Seconds(1) end)
    UnitOnTaxi = onTaxi
    Send('FlightTimer', 'PLAYER_CONTROL_GAINED')
    -- A route through stops, taken from the flight master's map: Booty Bay to Light's Hope Chapel (about 15 minutes).
    Only()
    local route = { { 18, 'Booty Bay, Stranglethorn' }, { 21, 'Kargath, Badlands' }, { 17, 'Hammerfall, Arathi' },
        { 76, 'Revantusk Village, The Hinterlands' }, { 68, "Light's Hope Chapel, Eastern Plaguelands" } }
    local slots = {}
    for i, node in ipairs(route) do slots[i] = { slotIndex = i, nodeID = node[1], name = node[2] } end
    NumTaxiNodes = function() return #route end
    TaxiNodeName = function(slot) return route[slot][2] end
    TaxiNodeGetType = function(slot) return slot == 1 and 'CURRENT' or 'REACHABLE' end
    GetNumRoutes = function(slot) return slot - 1 end
    TaxiGetNodeSlot = function(_, hop, from) return from and hop or hop + 1 end
    GetTaxiMapID = function() return 1 end
    C_TaxiMap = { GetAllTaxiNodes = function() return slots end }
    TakeTaxiNode, TaxiRequestEarlyLanding = function() end, function() end
    GetUnitSpeed = function() return 30.4, 7, 7, 4.7 end
    Only({ 'FlightTimer' })
    UnitOnTaxi = function() return true end
    Measure('Flight Timer: a route with 3 stops starts', 1, function()
        TakeTaxiNode(5); Send('FlightTimer', 'PLAYER_CONTROL_LOST'); AdvanceTime(0.2)
    end, 0)
    Seconds(10)
    Measure('Flight Timer: one second of a flight with stops (64 fps)', 50, function() Seconds(1) end)
    UnitOnTaxi = onTaxi
    Send('FlightTimer', 'PLAYER_CONTROL_GAINED')
    NumTaxiNodes, TaxiNodeName, TaxiNodeGetType, GetNumRoutes, TaxiGetNodeSlot, GetTaxiMapID = nil, nil, nil, nil, nil, nil
    C_TaxiMap, TakeTaxiNode, TaxiRequestEarlyLanding, GetUnitSpeed = nil, nil, nil, nil
    Only()
end)

-- Alt Dashboard notes your money and XP as they change. Not in older copies of the addon.
Section('Alt Dashboard', function()
    if not HST:GetModule('AltDashboard', true) then return end
    Only({ 'AltDashboard' })
    state.money = state.money or 50000
    Measure('Alt Dashboard: money changes', 300, function()
        state.money = state.money + 50; Send('AltDashboard', 'PLAYER_MONEY')
    end)
    Measure('Alt Dashboard: XP gain', 300, function()
        state.xp = state.xp + 10; Send('AltDashboard', 'PLAYER_XP_UPDATE', 'player')
    end)
    Only()
end)
'''

# Every tweak at once, from a cold login: what a player with everything turned on pays for the frequent events. The
# account has logged in before (introduced), so the setup wizard an account's first login opens stays closed: it is
# measured by itself, with the settings window.
EVERYTHING = r'''
HastesSuperTweaksDB = { global = { modules = {}, introduced = true, whatsNewSeen = HST.whatsNewRelease } }
for name in HST:IterateModules() do HastesSuperTweaksDB.global.modules[name] = true end
state.level, state.cap, state.xp, state.rested = 30, 10000, 2500, 300
state.inGuild, MY_GUILD = true, true
state.roster = {}
for i = 1, 200 do state.roster[i] = { name = 'Member' .. i .. '-TestRealm', rank = 'Member', note = 'Note ' .. i, officerNote = 'Alt of ' .. i } end
state.quests = {}
for i = 1, 20 do state.quests[i] = { questID = 700 + i, title = 'Quest ' .. i, reward = 500 + 10 * i } end
for i = 1, 16 do BAGS[0] = BAGS[0] or {}; BAGS[0][i] = { 2589, 20 } end
ITEMS[2589] = { name = 'Linen Cloth', level = 0, ilvl = 5, class = 7 }
state.cvars.enableFloatingCombatText = '1'
UNITS.nameplate1 = { guid = 'Creature-2', player = false, health = 100, maxHealth = 100, reaction = 2 }
PLATES.nameplate1 = CreateFrame('Frame', 'NamePlate1', WorldFrame)
local AURA = { isFullUpdate = true }
COMBAT_TEXT_INFO = { 120 }
-- Events the game sends many times a minute while you play, with their payloads.
local FREQUENT = {
    { 'UNIT_HEALTH', 'player' }, { 'UNIT_HEALTH', 'target' }, { 'UNIT_POWER_UPDATE', 'player', 'MANA' },
    { 'UNIT_POWER_FREQUENT', 'player', 'MANA' }, { 'UNIT_AURA', 'player', AURA }, { 'UNIT_AURA', 'target', AURA },
    { 'UNIT_COMBAT', 'player', 'WOUND', '', 120, 1 }, { 'UNIT_COMBAT', 'target', 'WOUND', 'CRITICAL', 250, 1 },
    { 'COMBAT_TEXT_UPDATE', 'DAMAGE' }, { 'UNIT_SPELLCAST_SUCCEEDED', 'player', 'Cast-1', 78, 0 },
    { 'UNIT_THREAT_LIST_UPDATE', 'target' }, { 'UNIT_INVENTORY_CHANGED', 'player' }, { 'PLAYER_TARGET_CHANGED' },
    { 'UPDATE_MOUSEOVER_UNIT' }, { 'NAME_PLATE_UNIT_ADDED', 'nameplate1' }, { 'NAME_PLATE_UNIT_REMOVED', 'nameplate1' },
    { 'SPELL_UPDATE_COOLDOWN', 0, 0, 0, 0, 0 }, { 'SPELL_UPDATE_USABLE' }, { 'ACTIONBAR_UPDATE_COOLDOWN' },
    { 'ACTIONBAR_UPDATE_STATE' }, { 'ACTIONBAR_UPDATE_USABLE' }, { 'CURSOR_CHANGED', false, 1, 0, 0 },
    { 'MODIFIER_STATE_CHANGED', 'LSHIFT', 1 }, { 'BAG_UPDATE', 0 }, { 'BAG_UPDATE_DELAYED' }, { 'BAG_UPDATE_COOLDOWN' },
    { 'ITEM_LOCK_CHANGED', 0, 1 }, { 'CHAT_MSG_SAY', Chat('hello', 'Thrall-TestRealm') },
    { 'CHAT_MSG_CHANNEL', Chat('LFM Deadmines', 'Thrall-TestRealm') }, { 'CHAT_MSG_GUILD', Chat('grats', 'Thrall-TestRealm') },
    { 'CHAT_MSG_WHISPER', Chat('hi', 'Thrall-TestRealm') }, { 'CHAT_MSG_BN_WHISPER', Chat('hi', 'Buddy') }, { 'CHAT_MSG_SYSTEM', Chat('Thrall has come online.', '') },
    { 'CHAT_MSG_LOOT', Chat('You receive loot: [Linen Cloth].', '') }, { 'CHAT_MSG_MONEY', Chat('You loot 12 Copper', '') },
    { 'CHAT_MSG_COMBAT_XP_GAIN', Chat('Kobold Miner dies, you gain 120 experience.', '') },
    { 'CHAT_MSG_SKILL', Chat('Your skill in Swords has increased to 31.', '') },
    { 'CHAT_MSG_ADDON', 'Questie', 'data', 'GUILD', 'Thrall-TestRealm' }, { 'QUEST_LOG_UPDATE' },
    { 'UNIT_QUEST_LOG_CHANGED', 'player' }, { 'PLAYER_XP_UPDATE', 'player' }, { 'UPDATE_EXHAUSTION' }, { 'PLAYER_MONEY' },
    { 'SKILL_LINES_CHANGED' }, { 'SPELLS_CHANGED' }, { 'SPELL_TEXT_UPDATE', 78 }, { 'PLAYER_GUILD_UPDATE', 'player' },
    { 'UNIT_FLAGS', 'player' }, { 'UI_ERROR_MESSAGE', 51, 'Out of range.' }, { 'GROUP_ROSTER_UPDATE' },
    { 'GUILD_ROSTER_UPDATE', false }, { 'UPDATE_INVENTORY_DURABILITY' }, { 'GET_ITEM_INFO_RECEIVED', 1234, true },
    { 'QUEST_DATA_LOAD_RESULT', 555, true }, { 'ZONE_CHANGED' }, { 'ZONE_CHANGED_INDOORS' }, { 'PLAYER_STARTED_MOVING' },
    { 'PLAYER_STOPPED_MOVING' }, { 'CVAR_UPDATE', 'cameraDistanceMaxZoomFactor', '2' },
}
local function label(e)
    local detail = type(e[2]) == 'string' and not e[1]:match('^CHAT_MSG_') and (' ' .. e[2]) or ''
    return e[1] .. detail
end
-- One busy second: every frequent event once, then 64 rendered frames with the timers they start.
local function busySecond()
    for _, e in ipairs(FREQUENT) do Dispatch(unpack(e)) end
    Seconds(1)
end

Section('Login, every tweak on (one cold run)', function()
    Measure('Login: load, world entry and first 10 s, every tweak on', 1, function()
        Dispatch('ADDON_LOADED', 'HastesSuperTweaks')
        state.loggedIn = true
        Dispatch('PLAYER_LOGIN')
        Dispatch('PLAYER_ENTERING_WORLD', true, false)
        Seconds(10)
    end, 0)
end)

Section('Every tweak on', function()
    Measure('Every tweak on: loading screen (event + 1 s)', 50, function()
        Dispatch('PLAYER_ENTERING_WORLD', false, false); Seconds(1)
    end)
    Measure('Every tweak on: one second of frames (64 fps)', 100, function() Seconds(1) end)
    Measure('Every tweak on: a fight (combat start, 1 s, end, 1 s)', 50, function()
        Dispatch('PLAYER_REGEN_DISABLED'); Seconds(1); Dispatch('PLAYER_REGEN_ENABLED'); Seconds(1)
    end)
    Measure('Every tweak on: level up (event + 7 s)', 20, function()
        Dispatch('PLAYER_LEVEL_UP', 30, 0, 0, 0, 0, 0, 0, 0, 0); Seconds(7)
    end)
    Measure('Every tweak on: busy second (each event + 64 frames)', 50, busySecond)
    Seconds(10)
end)

Section('Edit Mode, every tweak on', function()
    local X = mod('XPTracker')
    Measure('Edit Mode: opened and closed', 50, function()
        EditModeManagerFrame.active = true; EventRegistry:TriggerEvent('EditMode.Enter')
        EditModeManagerFrame.active = false; EventRegistry:TriggerEvent('EditMode.Exit')
    end)
    EditModeManagerFrame.active = true; EventRegistry:TriggerEvent('EditMode.Enter')
    Script(X.selection, 'OnDragStart')
    Measure('Edit Mode: XP bar dragged, one frame', 300, function() Script(X.selection, 'OnUpdate', FRAME) end)
    Script(X.selection, 'OnDragStop')
    EditModeManagerFrame.active = false; EventRegistry:TriggerEvent('EditMode.Exit')
    Seconds(1)
end)

Section('Every tweak on: one frequent event (immediate work; timers it starts run unmeasured)', function()
    for _, e in ipairs(FREQUENT) do
        Measure('All on: ' .. label(e), 300, function() Dispatch(unpack(e)) end)
        Seconds(3)
    end
end)

local features = HST:Features()
local function all(on) for _, m in ipairs(features) do HST:SetFeatureEnabled(m:GetName(), on) end end
Section('Every tweak off', function()
    all(false); Seconds(10)
    Measure('Every tweak off: one of each frequent event', 100, function()
        for _, e in ipairs(FREQUENT) do Dispatch(unpack(e)) end
    end)
    Measure('Every tweak off: one second of frames (64 fps)', 100, function() Seconds(1) end)
    Measure('Every tweak off: loading screen (event + 1 s)', 50, function()
        Dispatch('PLAYER_ENTERING_WORLD', false, false); Seconds(1)
    end)
end)

Section('One tweak on at a time: busy second (each frequent event once + 64 frames)', function()
    for _, m in ipairs(features) do
        local key = m:GetName()
        HST:SetFeatureEnabled(key, true); Seconds(10)
        Measure('Alone: ' .. m.info.name, 20, busySecond)
        HST:SetFeatureEnabled(key, false); Seconds(10)
    end
end)
'''

# Better Scrolling Combat Text, in a runtime of its own (its mocks give units and nameplates their own shape).
COMBAT_TEXT = r'''
local S = HST:GetModule('CombatText')
Only({ 'CombatText' })
S.db.profile.hideWorldText, S.db.profile.hideWorldDamage = false, false
-- Nameplate numbers, which aren't the default (the game's own numbers are).
S.db.profile.enemyMode = 'NAMEPLATE'
S:Apply()
for i = 1, 8 do
    local plate = CreateFrame('Frame', 'NamePlate' .. i, WorldFrame)
    plate:SetFrameLevel(10 + i)
    PLATES['nameplate' .. i], UNITS['nameplate' .. i] = plate, { hostile = true }
    Dispatch('NAME_PLATE_UNIT_ADDED', 'nameplate' .. i)
end
UNITS.raid7, UNITS.target = { hostile = false }, { hostile = true }
local function clear() AdvanceTime(10); if S.driver and S.driver.scripts.OnUpdate then Script(S.driver, 'OnUpdate', 10) end end
Section('Better Scrolling Combat Text (nameplate numbers on)', function()
    Measure('A raid member healed: not shown', 300, function() Dispatch('UNIT_COMBAT', 'raid7', 'HEAL', '', 500, 2) end)
    clear()
    local n = 0
    local function hit()
        n = n % 8 + 1
        Dispatch('UNIT_COMBAT', 'nameplate' .. n, 'WOUND', '', 250, 1)
    end
    Measure('Nameplate number: cold first hit', 1, hit, 0)
    Measure('Nameplate number: warmed saturated pool', 300, hit, 300)
    Measure('Nameplate removed and reused: event pair', 100, function()
        Dispatch('NAME_PLATE_UNIT_REMOVED', 'nameplate1')
        Dispatch('NAME_PLATE_UNIT_ADDED', 'nameplate1')
    end)
    clear()
    Measure('Your target hit: left to its nameplate', 300, function() Dispatch('UNIT_COMBAT', 'target', 'WOUND', '', 250, 1) end, 300)
    clear()
    local kinds = { 'DAMAGE', 'SPELL_DAMAGE', 'DAMAGE_CRIT', 'HEAL', 'PERIODIC_HEAL', 'DODGE' }
    local k = 0
    Measure('Damage and heals you take (game combat text)', 300, function()
        k = k % #kinds + 1
        COMBAT_TEXT_INFO[1], COMBAT_TEXT_INFO[2] = 120, 120
        Dispatch('COMBAT_TEXT_UPDATE', kinds[k])
    end, 300)
    clear()
    Measure('Your health changed, not low', 300, function() Dispatch('UNIT_HEALTH', 'player') end)
    Measure('Your mana changed, not low', 300, function() Dispatch('UNIT_POWER_UPDATE', 'player', 'MANA') end)
    Measure('Your energy changed', 300, function() Dispatch('UNIT_POWER_UPDATE', 'player', 'ENERGY') end)
    Measure('You cast a spell, no alert shown', 300, function()
        Dispatch('UNIT_SPELLCAST_SUCCEEDED', 'player', 'Cast-1', 78, 0); AdvanceTime(0.2)
    end)
    Measure('Skill-up message', 100, function()
        Dispatch('CHAT_MSG_SKILL', 'Your skill in Swords has increased to 31.', '', '', '', '', '', 0, 0, '', 0, 1, '', 0, false, false, false, false)
    end)
    clear()
    for i = 1, 8 do Dispatch('UNIT_COMBAT', 'nameplate' .. i, 'WOUND', '', 250, 1) end
    for i = 1, 6 do COMBAT_TEXT_INFO[1] = 100 * i; Dispatch('COMBAT_TEXT_UPDATE', 'DAMAGE') end
    AdvanceTime(0.5)
    Measure('One frame moving 8 nameplate numbers and 6 area texts', 300, function()
        state.time = state.time + 0.001
        Script(S.driver, 'OnUpdate', 0.001)
    end)
    clear()
    Measure('Nothing shown: one second of frames (64 fps)', 100, function() Seconds(1) end)
    -- A critical hit on a 4K screen (2160 pixels for the interface's 768 units) with Slug off: its pop grows past
    -- MOST_PIXELS, so it stretches for those frames.
    S.pixelScale, S.slug = 2160 / 768, false
    Measure('Nameplate crit on a 4K screen: the hit and its pop (13 frames)', 100, function()
        n = n % 8 + 1
        Dispatch('UNIT_COMBAT', 'nameplate' .. n, 'WOUND', 'CRITICAL', 250, 1)
        for _ = 1, 13 do state.time = state.time + FRAME; Script(S.driver, 'OnUpdate', FRAME) end
    end)
    S:Apply()
    clear()
end)
'''

# Combo Points on Nameplates, in a runtime of its own: a rogue, then a druid (the main runtime's player is a warrior,
# who has no combo points), with eight nameplates up and your target's points on its nameplate.
COMBO_POINTS = r'''
local key = HST:GetModule('NameplateComboPoints'):GetName()
Only({ key })
for i = 1, 8 do
    PLATES['nameplate' .. i], UNITS['nameplate' .. i] = NamePlate(i), { hostile = true }
    Dispatch('NAME_PLATE_UNIT_ADDED', 'nameplate' .. i)
end
-- Targets nameplate i's mob (none without i).
local function target(i)
    UNITS.target, PLATES.target = i and UNITS['nameplate' .. i], i and PLATES['nameplate' .. i]
    Dispatch('PLAYER_TARGET_CHANGED')
end
local function plates()
    Dispatch('NAME_PLATE_UNIT_REMOVED', 'nameplate5'); Dispatch('NAME_PLATE_UNIT_ADDED', 'nameplate5')
end
state.combo = 1
target(1)
Section('Combo Points on Nameplates (a rogue)', function()
    local n = 0
    Measure('Combo points: a point gained, or all spent (1 to 5)', 300, function()
        n = n % 5 + 1; state.combo = n
        Dispatch('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS')
    end)
    Measure('Combo points: your energy changed', 300, function() Dispatch('UNIT_POWER_UPDATE', 'player', 'ENERGY') end)
    Measure('Combo points: another nameplate removed and added', 300, plates)
    Measure("Combo points: your target's nameplate removed and added (+ a frame)", 100, function()
        Dispatch('NAME_PLATE_UNIT_REMOVED', 'nameplate1'); Dispatch('NAME_PLATE_UNIT_ADDED', 'nameplate1'); AdvanceTime(0)
    end)
    local t = 1
    Measure('Combo points: target changed between two mobs with points', 300, function() t = 3 - t; target(t) end)
    Measure('Combo points: points moved to another target', 300, function() Dispatch('COMBO_TARGET_CHANGED') end)
    state.combo = SECRET
    Measure('Combo points: count hidden from addons, a point gained', 300, function()
        Dispatch('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS')
    end)
    state.combo = 0; Dispatch('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS')
    Measure('Combo points: none on your target, power events', 300, function()
        Dispatch('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS'); Dispatch('UNIT_POWER_UPDATE', 'player', 'ENERGY')
    end)
    target(nil)
    Measure('Combo points: no target, another nameplate removed and added', 300, plates)
end)
Section('Combo Points on Nameplates (a druid)', function()
    HST:SetFeatureEnabled(key, false)
    PLAYER_CLASS[1], PLAYER_CLASS[2], state.powerType = 'Druid', 'DRUID', 0
    HST:SetFeatureEnabled(key, true)
    state.combo = 2
    target(1)
    Measure('Combo points, druid out of Cat Form: mana, target and nameplate events', 300, function()
        Dispatch('UNIT_POWER_UPDATE', 'player', 'MANA'); target(1); plates()
    end)
    Measure('Combo points, druid: into Cat Form and out (points shown, then hidden)', 100, function()
        state.powerType = 3; Dispatch('UNIT_DISPLAYPOWER', 'player')
        state.powerType = 0; Dispatch('UNIT_DISPLAYPOWER', 'player')
    end)
end)
Section('Combo Points on Nameplates off', function()
    HST:SetFeatureEnabled(key, false)
    Measure('Combo points off: power, target and nameplate events', 300, function()
        Dispatch('UNIT_POWER_UPDATE', 'player', 'COMBO_POINTS'); Dispatch('UNIT_DISPLAYPOWER', 'player'); target(1); plates()
    end)
end)
'''

# One merchant offer for the no-purchase Restock path, using the current client's table-returning API.
RESTOCK_MOCKS = r'''
function GetMerchantNumItems() return 1 end
function GetMerchantItemID(index) if index == 1 then return 2320 end end
C_MerchantFrame = { GetItemInfo = function(index)
    if index == 1 then
        return { price = 10, stackCount = 1, numAvailable = -1, isPurchasable = true, hasExtendedCost = false }
    end
end }
'''

# Selling, quest and group automation, and auto-decline, in a runtime of their own (on the automation mocks).
AUTOMATION = r'''
local S = HST:GetModule('SellClutter')
local hasSellJunk = HST:GetModule('SellJunk', true) ~= nil
local function fire(key, event, ...) return Send(key, event, ...) end
Only(hasSellJunk and { 'SellJunk', 'SellClutter', 'AutoRepair' } or { 'SellClutter', 'AutoRepair' })
state.class, state.level = 'WARRIOR', 30
-- A leveling character's bags: four 16-slot bags' worth of meat, cloth, greys, gear, food and potions, and 20 quests.
ITEMS[101] = { name = 'Stringy Wolf Meat', class = 7, sub = 8, price = 4 }
ITEMS[103] = { name = 'Linen Cloth', class = 7, sub = 5, price = 13 }
ITEMS[104] = { name = 'Plate Chestpiece', class = 4, sub = 4, equipLoc = 'INVTYPE_CHEST', price = 400, level = 20 }
ITEMS[109] = { name = 'Leather Vest', class = 4, sub = 2, equipLoc = 'INVTYPE_CHEST', price = 80, level = 10 }
ITEMS[110] = { name = 'Tough Jerky', class = 0, sub = 5, price = 1, level = 1 }
ITEMS[112] = { name = 'Minor Healing Potion', class = 0, sub = 1, price = 5, level = 1 }
ITEMS[130] = { name = 'Hearthstone', class = 15, sub = 0, price = 0 }
ITEMS[1].quality = 0
local kinds = { 101, 103, 104, 109, 110, 112, 130, 1 }
BAG_SIZE = 64
BAGS = {}
-- The bag slots, made once and put back after each visit's sales, so the scenario itself allocates nothing.
local SLOTS = {}
for slot = 1, 64 do SLOTS[slot] = Slot(kinds[slot % #kinds + 1], 5); BAGS[slot] = SLOTS[slot] end
local function refill() for slot = 1, 64 do BAGS[slot] = SLOTS[slot] end end
state.quests = {}
for i = 1, 20 do state.quests[i] = { questID = 900 + i }; OBJECTIVES[900 + i] = { { type = 'item', text = 'Quest Thing ' .. i .. ': 1/8' } } end
Section('Sell Clutter (with Sell Junk and Repair on)', function()
    Measure('Vendor visit: 64 slots scanned, first sale + close', 50, function()
        if hasSellJunk then fire('SellJunk', 'MERCHANT_SHOW') end
        fire('SellClutter', 'MERCHANT_SHOW'); fire('AutoRepair', 'MERCHANT_SHOW')
        RunTimers()
        if hasSellJunk then fire('SellJunk', 'MERCHANT_CLOSED') end
        fire('SellClutter', 'MERCHANT_CLOSED'); fire('AutoRepair', 'MERCHANT_CLOSED')
        RunTimers()
        refill()
    end)
    Measure('Item tooltip: clutter, facts still fresh', 300, function() HoverItem(101) end)
    Measure('Item tooltip: not clutter, facts still fresh', 300, function() HoverItem(103) end)
    -- Slot 8 holds the meat stack; a bag button owner makes the tooltip check that particular copy's sale eligibility.
    local owner, previousOwner = BagButton(0, 8), GameTooltip.owner
    Measure('Bag item tooltip: clutter, facts still fresh', 300, function() HoverItem(101, owner) end)
    GameTooltip.owner = previousOwner
    Measure('Item tooltip: clutter, facts looked up again', 100, function() state.time = state.time + 5; HoverItem(101) end)
    Measure('Irrelevant item tooltip: expired facts', 100, function() state.time = state.time + 5; HoverItem(130) end)
    Measure('Bags changed away from a vendor (protection events)', 300, function()
        Dispatch('BAG_UPDATE_DELAYED'); Dispatch('QUEST_LOG_UPDATE')
    end)
end)
Section('Repair Automatically', function()
    Only({ 'AutoRepair' })
    Measure('Repair at a vendor: repaired, cost confirmed', 50, function()
        REPAIR.cost = 500
        Dispatch('MERCHANT_SHOW'); AdvanceTime(5); Dispatch('MERCHANT_CLOSED'); AdvanceTime(1)
    end)
    Only()
end)

Section('Restock at Vendors', function()
    local R = HST:GetModule('Restock')
    R.db.profile.items[2320] = 20
    R.db.profile.ammoWarning = false
    Only({ 'Restock' })
    ITEM_COUNTS[2320] = 20
    Measure('Restock: vendor plan, listed item already stocked', 300, function() R:Plan() end)
    Only()
end)

Section('Auto Accept & Turn In Quests, Skip NPC Chat', function()
    local questMods = HST:GetModule('AutoGossip', true) and { 'AutoQuests', 'AutoGossip' } or { 'AutoQuests' }
    Enable(questMods, true)
    Q.id = 4001
    Measure('Quest offered: accepted (QUEST_DETAIL)', 300, function() Dispatch('QUEST_DETAIL', 0) end)
    Measure('Quest handed in: progress + reward (one choice)', 300, function()
        Dispatch('QUEST_PROGRESS'); Dispatch('QUEST_COMPLETE')
    end)
    Q.gossip = { { name = 'Show me where I can fly.', gossipOptionID = 99, icon = 132057 } }
    Measure('Flight master: chat skipped (GOSSIP_SHOW)', 300, function() Dispatch('GOSSIP_SHOW', '') end)
    Q.gossip = { { name = 'Tell me about the war.', gossipOptionID = 98, icon = 132053 }, { name = 'Goodbye.', gossipOptionID = 97, icon = 132053 } }
    Q.gossipActive = { { questID = 4002, isComplete = true, title = 'Done Deal' } }
    Measure('Quest giver chat: finished quest picked (GOSSIP_SHOW)', 300, function() Dispatch('GOSSIP_SHOW', '') end)
    Q.gossipActive, Q.gossip = nil, { { name = 'Tell me about the war.', gossipOptionID = 98, icon = 132053 }, { name = 'Goodbye.', gossipOptionID = 97, icon = 132053 } }
    Measure('Chatty NPC: left alone (GOSSIP_SHOW)', 300, function() Dispatch('GOSSIP_SHOW', '') end)
    Enable(questMods, false)
end)

Section('Group & PvP automation', function()
    local oldSummon = HST:GetModule('AutoSummon', true) ~= nil
    if oldSummon then
        Enable({ 'AutoSummon', 'AutoResurrect', 'AutoReleasePvP' }, true)
        mod('AutoSummon').db.profile.delay = 5
    else
        Enable({ 'AutoAccept', 'BattlegroundAlerts' }, true)
        mod('AutoAccept').db.profile.delay = 5
        local bg = mod('BattlegroundAlerts')
        bg.db.profile.autoRelease = true
        bg:Apply()
    end
    state.inCombat = {}
    Measure('Summon offered: countdown, then accepted', 50, function() Dispatch('CONFIRM_SUMMON', 0, false); AdvanceTime(6) end)
    state.offerer = 'Elunara'
    Measure('Resurrection offered: accepted', 300, function() Dispatch('RESURRECT_REQUEST', 'Elunara') end)
    state.offerer = nil
    state.instanceType = 'pvp'
    Measure('Battleground death: spirit released', 100, function()
        state.ghost = false; Dispatch('PLAYER_DEAD'); AdvanceTime(1.5)
    end)
    state.instanceType, state.dead, state.ghost = 'none', false, false
    Measure('Loading screen outside battlegrounds: release check', 300, function()
        Send(oldSummon and 'AutoReleasePvP' or 'BattlegroundAlerts', 'PLAYER_ENTERING_WORLD', false, false)
    end)
    if oldSummon then
        Enable({ 'AutoSummon', 'AutoResurrect', 'AutoReleasePvP' }, false)
    else
        local bg = mod('BattlegroundAlerts')
        bg.db.profile.autoRelease = false
        Enable({ 'AutoAccept', 'BattlegroundAlerts' }, false)
    end
end)

Section('Auto-Decline', function()
    function GetPetitionInfo() return 'guild', 'Gank Squad', '', 0, 'Gankalot', false, 9 end
    function DeclinePetition() end
    function ClosePetition() end
    function UpdateInviteConfirmationDialogs() end
    state.roster = {}
    for i = 1, 200 do state.roster[i] = { name = 'Member' .. i .. '-TestRealm', rank = 'Member', guid = 'Player-' .. (5000 + i) } end
    state.inGuild = true
    for i = 1, 20 do FRIENDS[i] = { name = 'Friend' .. i .. '-TestRealm', guid = 'Player-' .. (6000 + i) } end
    CLUB = {}
    for i = 1, 50 do CLUB[i] = { name = 'Club' .. i .. '-TestRealm', guid = 'Player-' .. (7000 + i) } end
    HST.db.profile.trustFriends, HST.db.profile.trustGuild, HST.db.profile.trustCommunities = true, true, true
    local oldBlocks = HST:GetModule('BlockDuels', true) ~= nil
    if oldBlocks then
        Enable({ 'BlockDuels', 'BlockPartyInvites', 'BlockJoinRequests', 'DeclineCharters', 'BlockFriendRequests', 'BlockSharedQuests' }, true)
    else
        local D = mod('AutoDecline')
        local p = D.db.profile
        p.duels, p.partyInvites, p.joinRequests, p.charters, p.friendRequests, p.sharedQuests = true, true, true, true, true, true
        Enable({ 'AutoDecline' }, true)
    end
    Measure('Duel from a stranger: friends, guild, community checked', 100, function()
        Dispatch('DUEL_REQUESTED', 'Gankalot')
    end)
    Measure('Party invite from a guildmate: let through by GUID', 100, function()
        Dispatch('PARTY_INVITE_REQUEST', 'Member150', false, false, false, true, false, false, 'Player-5150', false)
    end)
    PENDING = 1
    Measure('Join request from a stranger: declined', 100, function()
        Dispatch('GROUP_INVITE_CONFIRMATION'); mod(oldBlocks and 'BlockJoinRequests' or 'AutoDecline').answered = nil
    end)
    PENDING = nil
    Measure('Guild charter from a stranger: declined', 100, function() Dispatch('PETITION_SHOW') end)
    Measure('Battle.net friend request: declined', 100, function()
        INVITES[1] = { inviteID = 7, accountName = 'Gankalot#1234' }
        Dispatch('BN_FRIEND_INVITE_ADDED', 7)
    end)
    PLAYERS.questnpc = { name = 'Gankalot', player = true, guid = 'Player-9' }
    Measure('Quest shared by a stranger: declined', 100, function() Dispatch('QUEST_DETAIL', 0) end)
    PLAYERS.questnpc = { name = 'Questgiver', player = false }
    Measure('Quest from an NPC: shared-quest check only', 300, function() Dispatch('QUEST_DETAIL', 0) end)
    if oldBlocks then
        Enable({ 'BlockDuels', 'BlockPartyInvites', 'BlockJoinRequests', 'DeclineCharters', 'BlockFriendRequests', 'BlockSharedQuests' }, false)
    else
        Enable({ 'AutoDecline' }, false)
    end
end)
'''

# Appearance Collector, and Sell Clutter keeping gear for its look, in a runtime of their own (the automation and clutter
# mocks, with WoW Forever's appearance collection, the game's combined bags and its vendor window).
APPEARANCES = r'''
-- An addon without Appearance Collector (an older base) stops here, so it reports none of these scenarios.
mod('Appearances')
local function fire(key, event, ...) return Send(key, event, ...) end
Only({ 'Appearances' })
state.class, state.level = 'WARRIOR', 30
-- A leveling character's bags: four 16-slot bags' worth of meat, cloth, food, potions and gear. Looks 1 and 2 are
-- new, 3 you have, 4 only another of your characters can learn.
ITEMS[101] = { name = 'Stringy Wolf Meat', class = 7, sub = 8, price = 4 }
ITEMS[103] = { name = 'Linen Cloth', class = 7, sub = 5, price = 13 }
ITEMS[104] = { name = 'Plate Chestpiece', class = 4, sub = 4, equipLoc = 'INVTYPE_CHEST', price = 400, level = 20, look = 3 }
ITEMS[109] = { name = 'Leather Vest', class = 4, sub = 2, equipLoc = 'INVTYPE_CHEST', price = 80, level = 10, look = 1 }
ITEMS[110] = { name = 'Tough Jerky', class = 0, sub = 5, price = 1, level = 1 }
ITEMS[111] = { name = 'Worn Shortsword', class = 2, sub = 7, equipLoc = 'INVTYPE_WEAPON', price = 30, level = 5, look = 2 }
ITEMS[112] = { name = 'Minor Healing Potion', class = 0, sub = 1, price = 5, level = 1 }
ITEMS[113] = { name = 'Apprentice Robe', class = 4, sub = 1, equipLoc = 'INVTYPE_ROBE', price = 20, level = 1, look = 4 }
LOOKS[1], LOOKS[2] = { player = true, account = true }, { player = true, account = true }
LOOKS[3], LOOKS[4] = { known = true, look = true, player = true, account = true }, { account = true }
local kinds = { 101, 103, 104, 109, 110, 112, 111, 113 }
BAG_SIZE = 64
BAGS = {}
-- The bag slots, made once and put back, so the scenarios themselves allocate nothing.
local SLOTS = {}
for slot = 1, 64 do SLOTS[slot] = Slot(kinds[slot % #kinds + 1], 1); BAGS[slot] = SLOTS[slot] end
local function refill() for slot = 1, 64 do BAGS[slot] = SLOTS[slot] end end
local bags, vest, meat = ContainerFrameCombinedBags, Slot(109, 1), Slot(101, 1)
MERCHANT = { 109, 111, 104, 113, 101, 103, 110, 112, 109, 111 }
BUYBACK = { 101, 103, 104, 109, 110, 111, 112, 113, 101, 103, 104, 109 }
state.quests = {}
bags:UpdateItems()
Section('Appearance Collector (64 bag slots, 24 gear)', function()
    Measure('Bags drawn, nothing changed (looks already read)', 300, function() bags:UpdateItems() end)
    Measure('Bags drawn, one slot now new gear or meat', 300, function()
        BAGS[1] = BAGS[1] == vest and meat or vest
        bags:UpdateItems()
    end)
    refill(); bags:UpdateItems()
    Measure('Collection changed: every mark checked again', 100, function()
        Dispatch('TRANSMOG_COLLECTION_SOURCE_ADDED', 3); RunTimers()
    end)
    Measure('Vendor page drawn: 10 items and the last one sold', 300, function() MerchantFrame_UpdateMerchantInfo() end)
    Measure('Buyback tab drawn: 12 items', 300, function() MerchantFrame_UpdateBuybackInfo() end)
    Measure('Item tooltip: gear with a new look', 300, function() HoverItem(109) end)
    Measure('Item tooltip: not gear', 300, function() HoverItem(101) end)
    HST:SetFeatureEnabled('Appearances', false)
    Measure('Appearance Collector off: bags drawn', 300, function() bags:UpdateItems() end)
    HST:SetFeatureEnabled('Appearances', true)
end)
Section('Sell Clutter keeping new appearances (with Sell Junk and Appearance Collector on)', function()
    local hasSellJunk = HST:GetModule('SellJunk', true) ~= nil
    Only(hasSellJunk and { 'SellJunk', 'SellClutter', 'Appearances' } or { 'SellClutter', 'Appearances' })
    Measure('Vendor visit: 64 slots scanned, 16 gear kept, first sale + close', 50, function()
        if hasSellJunk then fire('SellJunk', 'MERCHANT_SHOW') end
        fire('SellClutter', 'MERCHANT_SHOW')
        RunTimers()
        if hasSellJunk then fire('SellJunk', 'MERCHANT_CLOSED') end
        fire('SellClutter', 'MERCHANT_CLOSED')
        RunTimers()
        refill()
    end)
    Measure('Item tooltip: clutter kept for its look', 300, function() HoverItem(109) end)
    HST:SetFeatureEnabled('Appearances', false)
    Measure('Item tooltip: clutter kept for its look, Appearance Collector off', 300, function() HoverItem(109) end)
end)
'''

STARTUP_SETTINGS = r'''
Section('Startup and settings (one cold run, then warmed navigation)', function()
    Measure('ADDON_LOADED + PLAYER_LOGIN: cold initialization', 1, function()
        Dispatch('ADDON_LOADED', 'HastesSuperTweaks')
        state.loggedIn = true
        Dispatch('PLAYER_LOGIN')
    end, 0)
    Measure('Settings: first open', 1, function() HST:OpenSettings() end, 0)
    Measure('Settings: reopened modules list', 30, function() HST.settingsPanel.frame:Hide(); HST:OpenSettings() end)
    -- Dragging the window's grip lays it out again once a frame: one step of a drag, a pixel bigger or smaller.
    local grow = 1
    local function resizeStep()
        local panel = HST.settingsPanel
        grow = -grow
        panel:SetSize(panel.width + grow, panel.height + grow)
    end
    -- As after a while with the window open: every row pointed at once, so each has made its hover tint.
    for _, row in ipairs(HST.settingsPanel.rows) do
        if row:IsShown() then row.highlight:Show(); row.highlight:Hide() end
    end
    Measure('Settings: tweak list, one frame of a resize drag', 64, resizeStep)
    Measure('Settings: XP and tooltip page navigation', 30, function()
        HST:OpenSettings('XPTracker'); HST:OpenSettings('Tooltip')
    end)
    -- What every change to a setting costs (a slider drag is one a step): the open page refreshed.
    Measure('Settings: a refresh with the Tooltip page open', 30, function() HST.settingsPanel:Refresh() end)
    if HST:GetModule('AuraReminders', true) then
        HST:SetFeatureEnabled('AuraReminders', true)
        Measure('Settings: Aura Reminders page with a reminder', 1, function()
            local R = HST:GetModule('AuraReminders')
            HST:OpenSettings('AuraReminders'); R:Add(); R:Pick('6673'); HST:OpenSettings('Tooltip')
        end, 0)
        HST:SetFeatureEnabled('AuraReminders', false)
    end
    HST:OpenSettings('XPTracker')
    Measure('Settings: XP Tracker page, one frame of a resize drag', 64, resizeStep)
    Measure('Settings open on XP Tracker: combat start + end', 30, function()
        Dispatch('PLAYER_REGEN_DISABLED'); Dispatch('PLAYER_REGEN_ENABLED')
    end)
    HST.settingsPanel.frame:Hide()
    -- The setup wizard (not in older copies): built when it first opens, then a step forward and back with their
    -- slides. A second of frames with it open, at rest, and the same second with it closed again: the difference is
    -- its ambient loop, and closed it adds nothing to what the tweaks that are on do by themselves.
    if HST.ShowWelcome then
        Measure('Settings: setup wizard first open (0.5 s)', 1, function() HST:ShowWelcome(); Seconds(0.5) end, 0)
        local wizard = HastesSuperTweaksWelcome
        Measure('Settings: setup wizard, a step forward and back (0.5 s each)', 20, function()
            wizard.next:Click(); Seconds(0.5); wizard.back:Click(); Seconds(0.5)
        end)
        Seconds(6)
        Measure('Settings: setup wizard open, one second of frames', 30, function() Seconds(1) end)
        wizard:Hide()
        Measure('Settings: setup wizard closed, one second of frames', 30, function() Seconds(1) end)
    end
    -- What's new (not in older copies), in the same window: built when it first opens, then every step in turn.
    if HST.ShowWhatsNew then
        Measure("Settings: what's new first open (0.5 s)", 1, function() HST:ShowWhatsNew(); Seconds(0.5) end, 0)
        local tour = HastesSuperTweaksWelcome
        Measure("Settings: what's new, every step forward (0.5 s each)", 1, function()
            for _ = 1, 5 do tour.next:Click(); Seconds(0.5) end
        end, 0)
        tour:Hide()
        Measure("Settings: what's new closed, one second of frames", 30, function() Seconds(1) end)
    end
end)
'''

BAGS = r'''
local oldBags = HST:GetModule('AutoBags', true)
local bagKey = oldBags and 'AutoBags' or 'BagTweaks'
local B = HST:GetModule(bagKey)
if not oldBags then B.db.profile.autoEquip = true end
Only({ bagKey })
for bag = 1, 4 do Equip(bag, 4499); for slot = 1, 12 do Put(bag, slot, 2589) end end
for slot = 1, 16 do Put(0, slot, 2589) end
Send(bagKey, 'BAG_UPDATE_DELAYED')
Section('Auto-Equip Bags (64 occupied slots)', function()
    -- A newly encountered bag's capacity comes from its tooltip; clear only that item so every run reads the lines.
    Measure('Auto bags: uncached bag capacity tooltip lookup', 300, function()
        B.sizes[4496] = nil
        if B.BagSize then B:BagSize(4496) else B:Size(4496) end
    end)
    Measure('Auto bags: unchanged inventory event', 100, function() Send(bagKey, 'BAG_UPDATE_DELAYED') end)
    -- Each run: a smaller bag in the last slot (one bag event), then a bigger one looted and put on (two more).
    -- The bag mocks allocate their slots' contents: that part alone is the control, subtracted.
    local function smallerBag() Equip(4, 4497); for slot = 1, 10 do Put(4, slot, 2589) end; Put(0, 16, nil) end
    Measure('Auto bags: bigger bag looted and equipped (3 bag events)', 20, function()
        smallerBag(); Send(bagKey, 'BAG_UPDATE_DELAYED')
        Put(0, 16, 4499)
        Send(bagKey, 'BAG_UPDATE_DELAYED'); AdvanceTime(1); Send(bagKey, 'BAG_UPDATE_DELAYED')
    end, nil, function() smallerBag(); Put(0, 16, 4499) end)
end)
'''

BAG_CLEANER_MOCKS = r'''
C_Container.GetContainerNumFreeSlots = function(bag)
    if bag ~= 0 then return 0, 0 end
    local free = 0
    for slot = 1, BAG_SIZE do if not BAGS[slot] then free = free + 1 end end
    return free, 0
end
local held
function GetCursorInfo() if held then return 'item', BAGS[held].itemID end end
function ClearCursor() held = nil end
C_Container.PickupContainerItem = function(_, slot) held = slot end
function DeleteCursorItem() BAGS[held], held = nil, nil end
'''

BAG_CLEANER = r'''
local B = HST:GetModule('BagCleaner')
Only({ 'BagCleaner' })
state.class, state.level = 'WARRIOR', 30
ITEMS[101] = { name = 'Stringy Wolf Meat', class = 7, sub = 8, price = 4 }
ITEMS[103] = { name = 'Linen Cloth', class = 7, sub = 5, price = 13 }
ITEMS[110] = { name = 'Tough Jerky', class = 0, sub = 5, price = 1, level = 1 }
ITEMS[130] = { name = 'Hearthstone', class = 15, sub = 0, price = 0 }
local kinds = { 101, 103, 110, 130 }
BAG_SIZE = 64
local SLOTS = {}
for slot = 1, 64 do SLOTS[slot] = Slot(kinds[slot % #kinds + 1], slot % 7 + 1) end
local function fill(upTo) for slot = 1, 64 do BAGS[slot] = slot <= upTo and SLOTS[slot] or nil end end
state.quests = {}
for i = 1, 20 do state.quests[i] = { questID = 900 + i }; OBJECTIVES[900 + i] = { { type = 'item', text = 'Quest Thing ' .. i .. ': 1/8' } } end
local function bagEvent() Send('BagCleaner', 'BAG_UPDATE_DELAYED'); AdvanceTime(B.DELAY) end
Section('Bag Cleaner (64 slots, 20 quests)', function()
    fill(32); bagEvent()
    Measure('Bag cleaner: bag event with plenty of free slots', 100, bagEvent)
    fill(62); AdvanceTime(5); bagEvent()
    Measure('Bag cleaner: bag event with low bags, items unchanged', 100, bagEvent)
    Measure('Bag cleaner: item deleted by a click, and the bag event after', 20, function()
        AdvanceTime(B.CLICK_GUARD)
        Script(B.frame.slots[1], 'OnClick', 'LeftButton')
        bagEvent()
        fill(62); bagEvent()
    end)
    -- Quest data arrives for every quest anyone asks about (other addons ask for hundreds at login).
    Measure('Bag cleaner: quest data it did not wait for, low bags', 300, function()
        Send('BagCleaner', 'QUEST_DATA_LOAD_RESULT', 12345, true); AdvanceTime(B.DELAY)
    end)
end)
'''

BREATH = r'''
Only({ 'BreathMeter' })
local B = HST:GetModule('BreathMeter')
PROGRESS.BREATH = 42000
Send('BreathMeter', 'MIRROR_TIMER_START', 'BREATH', 42000, 60000, -1, 0, 'Breath')
Section('Better Breath Meter', function()
    Measure('Breath bar: progress reading and redraw', 300, function()
        state.time = state.time + FRAME; PROGRESS.BREATH = PROGRESS.BREATH - 16
        Script(B.frame, 'OnUpdate', FRAME)
    end)
    Measure('Breath bar: dive and surface (timer start + stop)', 100, function()
        PROGRESS.BREATH = 60000
        Send('BreathMeter', 'MIRROR_TIMER_START', 'BREATH', 60000, 60000, -1, 0, 'Breath')
        Send('BreathMeter', 'MIRROR_TIMER_STOP', 'BREATH')
        AdvanceTime(1)
    end)
    Measure('Breath meter idle: one second of frames (64 fps)', 100, function() Seconds(1) end)
end)
'''

COUNTDOWN = r'''
-- Battleground Alerts with only its countdown bar on (older bases lack it).
local A = HST:GetModule('BattlegroundAlerts')
if not A.Countdown then return end
local p = A.db.profile
p.invite, p.gates, p.result, p.countdown = false, false, false, true
Only({ 'BattlegroundAlerts' })
A:Apply()
local C = A.Countdown
Send('BattlegroundAlerts', 'START_TIMER', 0, 90, 120)
Section('Battleground Alerts: countdown bar', function()
    Measure('Countdown bar: redraw', 300, function()
        state.time = state.time + FRAME
        Script(C.frame, 'OnUpdate', FRAME)
    end)
    Measure('Countdown bar: start and stop', 100, function()
        Send('BattlegroundAlerts', 'START_TIMER', 2, 10, 10)
        Send('BattlegroundAlerts', 'CANCEL_PLAYER_COUNTDOWN')
    end)
    Measure('Countdown idle: one second of frames (64 fps)', 100, function()
        Send('BattlegroundAlerts', 'STOP_TIMER_OF_TYPE', 0); Seconds(1)
    end)
end)
'''

# Aura Reminders reads two buffs by name on every aura change in combat, and draws the ones missing.
REMINDER_MOCKS = r'''
PERMISSIVE_FRAMES = true
REMINDER_AURAS = { ['Battle Shout'] = { expirationTime = 200, duration = 120, sourceUnit = 'player' },
    ['Arcane Intellect'] = { expirationTime = 0, duration = 0, sourceUnit = 'player' } }
C_UnitAuras = C_UnitAuras or {}
C_UnitAuras.GetAuraDataBySpellName = function(_, name) return REMINDER_AURAS[name] end
C_Spell = C_Spell or {}
C_Spell.GetSpellName = function(id) if id == 6673 then return 'Battle Shout' elseif id == 78 then return 'Heroic Strike' end end
C_Spell.EnableSpellRangeCheck = function() end
C_Spell.IsSpellInRange = function() return true end
function UnitIsDeadOrGhost() return false end
function IsInGroup() return false end
'''
REMINDERS = r'''
Section('Aura Reminders', function()
    Only({ 'AuraReminders' })
    local R = mod('AuraReminders')
    local shoutReminder, intellect = R.NewReminder(), R.NewReminder()
    shoutReminder.aura, intellect.aura = 'Battle Shout', 'Arcane Intellect'
    R.db.profile.reminders = { shoutReminder, intellect }
    R:Apply()
    local INFO = {}
    Measure('Aura reminders: combat starts and ends', 100, function()
        Send('AuraReminders', 'PLAYER_REGEN_DISABLED'); Send('AuraReminders', 'PLAYER_REGEN_ENABLED')
    end)
    Send('AuraReminders', 'PLAYER_REGEN_DISABLED')
    Measure('Aura reminders: an aura changes in combat, buffs on', 300, function()
        Send('AuraReminders', 'UNIT_AURA', 'player', INFO)
    end)
    local shout = REMINDER_AURAS['Battle Shout']
    REMINDER_AURAS['Battle Shout'] = nil
    Measure('Aura reminders: an aura changes in combat, one reminder showing', 300, function()
        Send('AuraReminders', 'UNIT_AURA', 'player', INFO)
    end)
    Measure('Aura reminders: one second of frames, a reminder blinking (64 fps)', 30, function() Seconds(1) end)
    Measure('Aura reminders: you cast a spell in combat', 300, function()
        Send('AuraReminders', 'UNIT_SPELLCAST_SUCCEEDED', 'player', 'Cast-1', 133)
    end)
    REMINDER_AURAS['Battle Shout'] = shout
    Send('AuraReminders', 'PLAYER_REGEN_ENABLED')
end)

-- An out of melee range reminder hears when Auto Attack's range to the target changes, and skips other spells'.
Section('Aura Reminders: melee range', function()
    Only({ 'AuraReminders' })
    local R = mod('AuraReminders')
    local melee = R.NewReminder()
    melee.aura, melee.delay = R.MELEE, 0
    R.db.profile.reminders = { melee }
    R:Apply()
    Send('AuraReminders', 'PLAYER_REGEN_DISABLED')
    Measure('Aura reminders: target leaves and comes back into melee range in combat', 300, function()
        Send('AuraReminders', 'SPELL_RANGE_CHECK_UPDATE', 6603, false, true)
        Send('AuraReminders', 'SPELL_RANGE_CHECK_UPDATE', 6603, true, true)
    end)
    Measure('Aura reminders: another spell goes out of range in combat', 300, function()
        Send('AuraReminders', 'SPELL_RANGE_CHECK_UPDATE', 133, false, true)
    end)
    Measure('Aura reminders: target changed in combat, melee range reminder', 300, function()
        Send('AuraReminders', 'PLAYER_TARGET_CHANGED')
    end)
    Send('AuraReminders', 'PLAYER_REGEN_ENABLED')
end)

-- The Cooldown Manager lays out its icons often (every aura it tracks, every cooldown): each time, what it tracks is
-- looked through again.
Section('Aura Reminders: Cooldown Manager', function()
    Only({ 'AuraReminders' })
    local R = mod('AuraReminders')
    local viewer, item = CreateFrame('Frame', 'BuffIconCooldownViewer'), CreateFrame('Frame')
    local info, items = { spellID = 6673 }, { item }
    item.GetCooldownInfo = function() return info end
    item.IsActive = function() return true end
    item.SetIsActive = function() end
    item.GetAuraDataCached = function() return REMINDER_AURAS['Battle Shout'] end
    viewer.GetItemFrames = function() return items end
    viewer.RefreshLayout = function() end
    local shoutReminder = R.NewReminder()
    shoutReminder.aura = 'Battle Shout'
    R.db.profile.reminders = { shoutReminder }
    R:Apply()
    Send('AuraReminders', 'PLAYER_REGEN_DISABLED')
    Measure('Aura reminders: the Cooldown Manager lays out its icons in combat', 300, function() viewer:RefreshLayout() end)
    Send('AuraReminders', 'PLAYER_REGEN_ENABLED')
    Only({})
    Measure('Aura reminders off: the Cooldown Manager lays out its icons', 300, function() viewer:RefreshLayout() end)
end)
'''

# Swing Timer Style restyles the game's own bars from hooks on their methods: the scenarios call those methods as the
# game does (each swing starts and ends one bar; the game's own filling, an OnUpdate, isn't the addon's).
SWING = r'''
Section('Swing Timer Style', function()
    Only({ 'SwingTimer' }); AdvanceTime(10)
    local main, off, ranged = SwingTimerMainHandFrame, SwingTimerOffHandFrame, SwingTimerRangedFrame
    Measure('Swing timer: a melee swing, then idle (start, end, idle check)', 300, function()
        main:ResetSwingTimer(2); AdvanceTime(2); main:ClearSwingTimer(); AdvanceTime(1.5)
    end)
    Measure('Swing timer: steady melee swings (each ends as the next starts)', 300, function()
        main:ClearSwingTimer(); main:ResetSwingTimer(2); AdvanceTime(2)
    end)
    Measure('Swing timer: melee, then shooting (the bars take turns)', 100, function()
        main:ResetSwingTimer(2); AdvanceTime(2); main:ClearSwingTimer()
        ranged:ResetSwingTimer(3); AdvanceTime(3); ranged:ClearSwingTimer(); AdvanceTime(1.5)
    end)
    Measure('Swing timer: target out of range and back', 300, function() main:SetOutOfRange(true); main:SetOutOfRange(false) end)
    Measure('Swing timer: Edit Mode opened and closed', 100, function()
        main:SetIsInEditMode(true); off:SetIsInEditMode(true); ranged:SetIsInEditMode(true)
        main:SetIsInEditMode(false); off:SetIsInEditMode(false); ranged:SetIsInEditMode(false)
    end)
    Measure('Swing timer idle: one second of frames (64 fps)', 100, function() Seconds(1) end)
    Only()
    Measure('Swing timer turned off: a melee swing (its hooks stay, and return)', 300, function()
        main:ResetSwingTimer(2); AdvanceTime(2); main:ClearSwingTimer(); AdvanceTime(1.5)
    end)
end)
'''

# Zone Levels on World Map: the map's area label sets the hovered zone's name every frame while the map is open.
ZONE_MOCKS = r'''
C_Map = { GetMapInfo = function(id) return { mapID = id, name = id == 1434 and 'Stranglethorn Vale' or 'Zone ' .. id } end }
QuestDifficultyColors = { difficult = { r = 1, g = 0.5, b = 0.25 } }
function GetQuestDifficultyColor() return { r = 0.25, g = 0.75, b = 0.25 } end
-- The label as plain tables, so what the map itself does each frame isn't counted, only the tweak's hook.
local label = {}
label.Name ={ GetText = function(self) return self.text end, SetText = function(self, text) self.text = text end }
function label:EvaluateLabels() end
WorldMapFrame = CreateFrame('Frame')
WorldMapFrame.dataProviders = { [{ Label = label }] = true }
ZONE_LABEL = label
'''

ZONES = r'''
if not HST:GetModule('ZoneLevels', true) then return end
Only({ 'ZoneLevels' })
local label = ZONE_LABEL
Section('Zone Levels on World Map', function()
    Measure('Zone levels: a frame hovering a zone (the map sets its name)', 300, function()
        label.Name:SetText('Stranglethorn Vale'); label:EvaluateLabels()
    end)
    Measure('Zone levels: a frame hovering a place with no range', 300, function()
        label.Name:SetText('Booty Bay'); label:EvaluateLabels()
    end)
end)
'''


# Druid Mana in Forms, for a druid in cat form (on any other class it registers nothing), in a runtime of its own.
DRUID = r'''
Only({ 'DruidMana' })
local D = HST:GetModule('DruidMana')
Section('Druid Mana in Forms (a druid)', function()
    Measure('Druid mana: mana changed in cat form', 300, function()
        state.mana = state.mana == 1860 and 1880 or 1860
        Dispatch('UNIT_POWER_UPDATE', 'player', 'MANA')
    end)
    Measure('Druid mana: energy changed in cat form', 300, function() Dispatch('UNIT_POWER_UPDATE', 'player', 'ENERGY') end)
    D.db.profile.textFormat = 'percent'; D:Apply()
    Measure('Druid mana: mana changed in cat form, as a percentage', 300, function()
        Dispatch('UNIT_POWER_UPDATE', 'player', 'MANA')
    end)
    D.db.profile.textFormat = 'mana'; D:Apply()
    Measure('Druid mana: shifted to caster form and back to cat form', 100, function()
        state.powerType = 0; Dispatch('UNIT_DISPLAYPOWER', 'player')
        state.powerType = 3; Dispatch('UNIT_DISPLAYPOWER', 'player')
    end)
    state.powerType = 0; Dispatch('UNIT_DISPLAYPOWER', 'player')
    Measure('Druid mana: mana changed in caster form', 300, function() Dispatch('UNIT_POWER_UPDATE', 'player', 'MANA') end)
    Measure('Druid mana: one second of frames (64 fps)', 100, function() Seconds(1) end)
end)
'''


SUPER_AH_MOCKS = TOOLTIP_MOCKS + r'''
C_AuctionHouse = { SendBrowseQuery = function() end }
Enum.TooltipDataType.Item = 0
function GetServerTime() return 1800000000 end
ITEM_INFO = { 'Peacebloom', 'link', 1, 5, 1, 'Trade', 'Herb', 20, '', 1, 4, 7, 0, 0, 0 }
C_Item = { GetItemInfo = function() return unpack(ITEM_INFO) end, GetDetailedItemLevelInfo = function() return 5 end,
    GetItemInfoInstant = function() return 2589, 'Trade', 'Cloth', '', 132889, 7, 5 end }
function IsShiftKeyDown() return false end
debugprofilestop = debugprofilestop or function() return GetTime() * 1000 end
'''

SUPER_AH = r'''
-- The base of a pull request that adds this tweak doesn't have it.
local S = HST:GetModule('SuperAuctionHouse', true)
if not S then return end
Only({ 'SuperAuctionHouse' })
local fill = POSTCALLS[Enum.TooltipDataType.Item]
local data, unknown = { id = 2447 }, { id = 2448 }
Section('Super Auction House: item tooltips', function()
    Only({})
    Measure('Item tooltip: tweak off (hook already installed by an earlier enable)', 300, function() fill(GameTooltip, data) end)
    Only({ 'SuperAuctionHouse' })
    S.Prices.Record(2447, 12345, 20)
    RunTimers()
    Measure('Item tooltip: redraw of the same item', 300, function() fill(GameTooltip, data) end)
    Measure('Item tooltip: item with no saved price, redraw', 300, function() fill(GameTooltip, unknown) end)
    Measure('Item tooltip: first draw after prices changed', 100, function()
        S.Tooltip.Forget()
        fill(GameTooltip, data)
    end)
    S.db.profile.tipMean, S.db.profile.tipAge = true, true
    S:Apply()
    Measure('Item tooltip: every line on, redraw', 300, function() fill(GameTooltip, data) end)
    -- The lines added with the change from usual, the best price and your own auctions (older bases lack them).
    if S.db.profile.tipBest ~= nil then
        local p = S.db.profile
        p.tipTrend, p.tipDetail, p.tipOnSale, p.tipBest, p.tipPosted = true, true, true, true, true
        S:Apply()
        S.Tooltip.Forget()
        fill(GameTooltip, data)
        Measure('Item tooltip: trend, best, on sale and posted lines on, redraw', 300, function() fill(GameTooltip, data) end)
        Measure('Item tooltip: trend, best, on sale and posted lines on, first draw', 100, function()
            S.Tooltip.Forget()
            fill(GameTooltip, data)
        end)
    end
end)

-- What your other characters have (older bases lack it): the tooltip's line per character, a bag change, which
-- nothing here hears, and the count of this character's bags as it logs out.
if S.Alts then
    Section('Super Auction House: other characters', function()
        -- Off and on again: what the others have is added up at the first ask after the tweak turns on.
        Only({})
        S.db.global.alts.TestRealm = {
            ['Alt One'] = { bags = { [2447] = 12 }, bank = { [2447] = 40 } },
            ['Alt Two'] = { mail = { [2447] = 5 } },
        }
        Only({ 'SuperAuctionHouse' })
        S.db.profile.tipAlts = true
        S:Apply()
        fill(GameTooltip, data)
        Measure("Item tooltip: other characters' counts on, redraw", 300, function() fill(GameTooltip, data) end)
        Measure("Item tooltip: other characters' counts on, first draw", 100, function()
            S.Tooltip.Forget()
            fill(GameTooltip, data)
        end)
        Measure("Bag change, other characters' items saved", 300, function() Send('SuperAuctionHouse', 'BAG_UPDATE_DELAYED') end)
        -- One bag of 16 stacks.
        C_Container = C_Container or {}
        C_Container.GetContainerNumSlots = C_Container.GetContainerNumSlots or function(bag) return bag == 0 and 16 or 0 end
        C_Container.GetContainerItemInfo = C_Container.GetContainerItemInfo
            or function(_, slot) return { itemID = 2400 + slot, stackCount = 5 } end
        Measure("Logout: this character's bags counted", 50, function() Send('SuperAuctionHouse', 'PLAYER_LOGOUT') end)
        -- A stack moves between a backpack and one of six character bank tabs. Include the delayed bag event
        -- and the time for any scheduled recount so the two versions measure the same transfer.
        local bank, kind, slots, info = C_Bank, Enum.BankType, C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo
        local tabs = { 6, 7, 8, 9, 10, 11 }
        Enum.BankType = { Character = 0 }
        C_Bank = { FetchPurchasedBankTabIDs = function() return tabs end }
        local deposited, stack = false, { itemID = 2447, stackCount = 20 }
        C_Container.GetContainerNumSlots = function(bag) return bag >= 6 and 24 or slots(bag) end
        C_Container.GetContainerItemInfo = function(bag, slot)
            if slot == 1 and (bag == 0 or bag == 6) then return (bag == 6) == deposited and stack or nil end
            return info(bag, slot)
        end
        Send('SuperAuctionHouse', 'BANKFRAME_OPENED')
        Measure('Bank: one stack moved, six character tabs', 100, function()
            deposited = not deposited
            Dispatch('BAG_UPDATE', 6)
            Dispatch('BAG_UPDATE', 0)
            Dispatch('BAG_UPDATE_DELAYED')
            AdvanceTime(0.6)
        end)
        Send('SuperAuctionHouse', 'BANKFRAME_CLOSED')
        C_Bank, Enum.BankType, C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = bank, kind, slots, info
        S.db.profile.tipAlts = false
        S:Apply()
    end)
end

-- The crafting queue (older bases lack it) hears bags only while the professions window is open with a recipe
-- queued: a bag change then, with 60 recipes saved and 5 of them queued, and one with the window closed.
if S.Queue and S.Recipes.Store then
    Section('Super Auction House: crafting queue', function()
        Only({ 'SuperAuctionHouse' })
        local saved = { name = 'Alchemy' }
        for i = 1, 60 do saved[2330 + i] = (118 + i) .. '*1:2447*1,765*2=Potion ' .. i end
        local recipes = S.Recipes.Store('recipes', true)
        wipe(recipes)
        recipes[171] = saved
        S.Recipes.Changed()
        for i = 1, 5 do S.Queue.Set(2330 + i, 20) end
        local skills, window, permissive = C_TradeSkillUI, ProfessionsFrame, PERMISSIVE_FRAMES
        PERMISSIVE_FRAMES = true -- the craft button is one of the game's own
        C_Item.GetItemQualityByID = C_Item.GetItemQualityByID or function() return 1 end
        C_Item.GetItemNameByID = C_Item.GetItemNameByID or function(id) return 'Item ' .. id end
        C_Item.GetItemCount = C_Item.GetItemCount or function() return 4 end
        local alchemy = { professionID = 171 }
        C_TradeSkillUI = {
            IsTradeSkillReady = function() return true end,
            GetChildProfessionInfo = function() return alchemy end,
            GetCraftableCount = function() return 3 end,
        }
        ProfessionsFrame = CreateFrame('Frame')
        S.Crafting.panel = S.Crafting.panel or CreateFrame('Frame', nil, CreateFrame('Frame'))
        Dispatch('TRADE_SKILL_LIST_UPDATE')
        RunTimers() -- the recipes' own read of the list
        Measure('Bag change, professions window open with recipes queued', 200, function() Dispatch('BAG_UPDATE_DELAYED') end)
        Dispatch('TRADE_SKILL_CLOSE')
        Measure('Bag change, recipes queued, professions window closed', 300, function() Dispatch('BAG_UPDATE_DELAYED') end)
        for i = 1, 5 do S.Queue.Set(2330 + i, 0) end
        wipe(recipes)
        S.Recipes.Changed()
        C_TradeSkillUI, ProfessionsFrame, PERMISSIVE_FRAMES = skills, window, permissive
    end)
end

-- An item's auctions arrive a page at a time: with 500 read, the page that brings 50 more.
if S.Net and S.Net.Listings then
    Section('Super Auction House: auction listings', function()
        Only({ 'SuperAuctionHouse' })
        local AH = C_AuctionHouse
        local key = { itemID = 2589, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
        local rows = {}
        for i = 1, 550 do
            rows[i] = { auctionID = i, buyoutAmount = 1000 + i, quantity = 1, owners = {}, totalNumberOfOwners = 1,
                timeLeft = 2, itemKey = key, itemLink = 'link' }
        end
        local count = 500
        local info = { isCommodity = false, isEquipment = false, itemName = 'Linen Cloth', quality = 1 }
        AH.IsThrottledMessageSystemReady = function() return true end
        AH.GetItemKeyInfo = function() return info end
        AH.MakeItemKey = function(itemID) return { itemID = itemID } end
        AH.SendSearchQuery = function() end
        AH.SendSellSearchQuery = function() end
        AH.RequestMoreItemSearchResults = function() return false end
        AH.GetNumItemSearchResults = function() return count end
        AH.GetItemSearchResultInfo = function(_, i) return rows[i] end
        AH.HasFullItemSearchResults = function() return false end
        S.Net.Start()
        local request = S.Net.Listings(key, nil, function() end)
        Dispatch('ITEM_SEARCH_RESULTS_UPDATED', key)
        count = 550
        Measure('Auction listing: a page of 50 more auctions, 500 already read', 50, function()
            -- Back to 500 read, for a page to add to.
            local entries = request.entries
            if request.read then
                request.read = 500
                for i = #entries, 501, -1 do entries[i] = nil end
            end
            Dispatch('ITEM_SEARCH_RESULTS_ADDED', key)
        end)
        S.Net.CancelListings(request)
        S.Net.Stop()
    end)
end

-- What a scan costs to save: a batch of prices written as a frame allows (P.Record then its flush), first for items
-- the realm has never seen and then for the same ones again, which is what a second scan the same day does.
Section('Super Auction House: saving a scan', function()
    Only({ 'SuperAuctionHouse' })
    S.Prices.Activate()
    local BATCH = 200
    local function WriteBatch(from)
        for i = 0, BATCH - 1 do
            S.Prices.Record(from + i, 1000 + i, 5, 1200 + i)
        end
        -- The writes take a moment of each frame until the queue is empty.
        for _ = 1, 20 do RunTimers() end
    end
    local at = 900000
    Measure('Scan write: ' .. BATCH .. ' prices the realm has never seen', 5, function()
        at = at + BATCH
        WriteBatch(at)
    end)
    local same = at + BATCH
    WriteBatch(same)
    Measure('Scan write: ' .. BATCH .. ' prices seen again the same day', 20, function()
        WriteBatch(same)
    end)
end)

-- History reads auction mail as the inbox changes: a mailbox of sale letters over a long history.
Section('Super Auction House: auction mail', function()
    local letters = {}
    for i = 1, 20 do letters[i] = { 'Linen Cloth', 'Buyer' .. i, 1000 + i } end
    local days = 29.5001
    function GetInboxNumItems() return #letters end
    function GetInboxHeaderInfo(i)
        return nil, nil, 'Auction House', 'Auction successful: Linen Cloth', letters[i][3], 0, days, 0, true, false,
            true, false, false, 0, nil
    end
    function GetInboxInvoiceInfo(i)
        return 'seller', letters[i][1], letters[i][2], letters[i][3], 0, 100, 50, 0, 0, 0, 1, false
    end
    function GetInboxText() end
    AUCTION_SOLD_MAIL_SUBJECT = 'Auction successful: %s'
    local book = {}
    for i = 1, 5000 do book[i] = { k = 'sold', t = 1700000000 + i * 60, n = 'Old Item', i = 1, q = 1, g = 10, c = 'Haste' } end
    S.db.global.ledger.TestRealm = book
    -- The first visit's letters are read as the game's list of them arrives.
    local listener
    local Create = CreateFrame
    function CreateFrame(...)
        listener = Create(...)
        return listener
    end
    S.History.MailOpened()
    CreateFrame = Create
    days = 29.5
    CallIn(listener.scripts.OnEvent, listener, 'MAIL_INBOX_UPDATE')
    for _ = 1, 3 do RunTimers() end
    S.History.MailClosed()
    assert(#book == 5020, 'the letters were not read')
    Measure('Mailbox opened: 20 auction letters already read, 5000 older records', 50, function()
        S.History.MailOpened()
        RunTimers()
        S.History.MailClosed()
    end)
end)
'''

# Group Finder: 40 dungeons, 100 listings of one to five players, and 50 players on Who.
GROUP_FINDER_MOCKS = r'''
PERMISSIVE_FRAMES = true
local classes = { 'WARRIOR', 'MAGE', 'PRIEST', 'ROGUE', 'DRUID' }
local roles = { 'TANK', 'HEALER', 'DAMAGER', 'DAMAGER', 'DAMAGER' }
LFG_ACTIVITIES, LFG_IDS, LFG_RESULTS = {}, {}, {}
for id = 1, 40 do LFG_ACTIVITIES[id] = id end
for id = 1, 100 do
    LFG_IDS[id] = id
    local count = id % 5 + 1
    local players = {}
    for i = 1, count do
        players[i] = { name = 'Player' .. id .. '-' .. i, classFilename = classes[i], level = 8 + i, assignedRole = roles[i],
            areaName = 'Elwynn Forest', isLeader = i == 1, lfgRoles = { tank = false, healer = i == 2, dps = true } }
    end
    LFG_RESULTS[id] = { info = { searchResultID = id, leaderName = 'Leader' .. id, numMembers = count,
        activityIDs = { id % 40 + 1, (id + 7) % 40 + 1 }, partyGUID = 'Party-' .. id, generalPlaystyle = id % 4 + 1,
        comment = id % 3 == 0 and 'Need a healer' or '', voiceMode = 0, newPlayerFriendly = id % 7 == 0,
        numGuildMates = 0, numCharFriends = 0, numBNetFriends = 0, isDelisted = false, hasSelf = false, age = id * 30 },
        players = players }
end
C_LFGList = {
    Search = function() end,
    GetSearchResultInfo = function(id) return LFG_RESULTS[id] and LFG_RESULTS[id].info end,
    GetSearchResultPlayerInfo = function(id, i) return LFG_RESULTS[id] and LFG_RESULTS[id].players[i] end,
    GetFilteredSearchResults = function() return #LFG_IDS, LFG_IDS end,
    GetSearchResultMemberCounts = function() return { TANK_REMAINING = 1, HEALER_REMAINING = 0, DAMAGER_REMAINING = 1 } end,
    GetActivityInfoTable = function(id)
        return { fullName = 'Dungeon ' .. id, shortName = '', categoryID = 2, maxNumPlayers = 5,
            minLevelSuggestion = id % 2 == 0 and 5 or 20, maxLevelSuggestion = id % 2 == 0 and 15 or 30 }
    end,
    GetAvailableCategories = function() return { 2, 6 } end,
    GetLfgCategoryInfo = function(id) return { name = id == 2 and 'Dungeons' or 'Custom' } end,
    GetAvailableActivities = function() return LFG_ACTIVITIES end,
    HasActiveEntryInfo = function() return false end,
    GetActiveEntryInfo = function() return nil end,
    IsPlayerAuthenticatedForLFG = function() return true end,
}
C_LFGListRoles = { GetRoles = function() return { tank = false, healer = false, dps = true } end, SetRoles = function() end }
WHO_RESULTS = {}
for i = 1, 50 do
    WHO_RESULTS[i] = { fullName = 'Who' .. i, level = i, filename = 'MAGE', classStr = 'Mage', raceStr = 'Human',
        fullGuildName = i % 2 == 0 and 'Guild' or '', area = 'Stormwind City' }
end
C_FriendList = {
    SendWho = function() end, SetWhoToUi = function() end,
    GetNumWhoResults = function() return #WHO_RESULTS, #WHO_RESULTS end,
    GetWhoInfo = function(i) return WHO_RESULTS[i] end,
}
function UnitIsGroupLeader() return false end
function UnitIsGroupAssistant() return false end
function UnitGroupRolesAssigned() return 'DAMAGER' end
function InCombatLockdown() return false end
function GetZoneText() return 'Elwynn Forest' end
LE_PARTY_CATEGORY_HOME = 1
UISpecialFrames = UISpecialFrames or {}
'''

GROUP_FINDER = r'''
local G = HST:GetModule('GroupFinder', true)
if not G or G.info.unavailable then return end
Section('Group Finder (100 listings, 50 players on Who)', function()
    Only({ 'GroupFinder' })
    Measure('Window closed: group roster change', 300, function() Dispatch('GROUP_ROSTER_UPDATE') end)
    local Win = G.Window
    G.db.profile.searchOnOpen = false
    G.db.char.hideFull = false
    G.db.profile.hideFull = false -- where older copies keep it
    -- The mocks don't run OnShow or OnSizeChanged, where the game lays a list out.
    local function LayOut()
        for _, f in ipairs(ALL_FRAMES) do
            if rawget(f, 'Layout') and rawget(f, 'Render') and rawget(f, 'shown') then f:Layout() end
        end
    end
    Win.Open('find', true)
    LayOut()
    Seconds(1)
    Measure('Search: 100 listings received', 30, function()
        G.Find.Search()
        Dispatch('LFG_LIST_SEARCH_RESULTS_RECEIVED')
    end)
    -- The rows the search brought fade in over the next frames: done before the next scenario, which measures one
    -- update rather than what's left of the search.
    Seconds(1)
    Measure('One listing updated, then a frame', 300, function()
        Dispatch('LFG_LIST_SEARCH_RESULT_UPDATED', 5)
        RenderFrame(FRAME)
    end)
    Measure('20 listings updated in one frame', 50, function()
        for id = 1, 20 do Dispatch('LFG_LIST_SEARCH_RESULT_UPDATED', id) end
        RenderFrame(FRAME)
    end)
    Measure('Group roster change, then a frame', 300, function()
        Dispatch('GROUP_ROSTER_UPDATE')
        RenderFrame(FRAME)
    end)
    local edit = G.Find.filter.edit
    local typed = false
    Measure('Filter box: a letter typed or erased', 300, function()
        typed = not typed
        edit:SetText(typed and 'n' or '')
        Script(edit, 'OnTextChanged', true)
    end)
    edit:SetText('')
    Script(edit, 'OnTextChanged', true)
    Win.Select('who')
    LayOut()
    Measure('Who results: 50 players', 100, function() Dispatch('WHO_LIST_UPDATE') end)
    Win.Select('find')
    Measure('Who results with Find open', 100, function() Dispatch('WHO_LIST_UPDATE') end)
    Measure('Switch to My Listing and back to Find', 50, function()
        Win.Select('listing')
        Win.Select('find')
    end)
    Win.Close()
end)
'''

def runtime(prelude, scenario, start=True, measure_load=False):
    """Loads the addon on these mocks and runs a scenario script; a failure is reported, and the other runtimes go on."""
    quiet = "print = function(...) io.stderr:write(table.concat({ ... }, '\\t'), '\\n') end\n" if JSON else ''
    try:
        lua = harness.new_runtime(quiet + prelude + ('DETAIL = true\n' if DETAIL else '') + COUNTERS
                                  + (FILE_LOAD if measure_load else ''))
        lua.globals().EMIT = REPORT.emit
        if measure_load:
            lua.globals().finish_file_load()
        lua.execute('MarkAddonGlobals()')
        if start:
            harness.start(lua)
        lua.execute(HELPERS + scenario)
        errors = list(lua.eval('ERRORS').values())
        if errors:
            REPORT.fail('runtime', '\n'.join(errors))
    except Exception as error:  # an error outside a section: the rest of this runtime can't run
        REPORT.fail('runtime', error)


def main():
    full = ('MODERN_SPELLBOOK = true\n' + TOOLTIP_MOCKS + mock('items_mocks.lua') + mock('loot_mocks.lua') + SIMPLE_MOCKS
            + MENU_MOCKS + BREATH_MOCKS + SWING_MOCKS + SETTINGS_MOCKS + mock('full_mocks.lua')
            + 'function UnitIsInMyGuild(unit) return MY_GUILD == true and unit == "mouseover" end\n')
    runtime(full, MAIN)
    runtime(full, EVERYTHING, start=False)
    runtime(mock('combattext_mocks.lua'), COMBAT_TEXT)
    runtime(mock('combattext_mocks.lua') + mock('combopoints_mocks.lua'), COMBO_POINTS)
    runtime(mock('automation_mocks.lua') + mock('clutter_mocks.lua') + RESTOCK_MOCKS, AUTOMATION)
    runtime(mock('automation_mocks.lua') + mock('clutter_mocks.lua') + mock('appearance_mocks.lua'), APPEARANCES)
    runtime(full, STARTUP_SETTINGS, start=False, measure_load=True)
    runtime(mock('bags_mocks.lua'), BAGS)
    runtime(mock('automation_mocks.lua') + mock('clutter_mocks.lua') + BAG_CLEANER_MOCKS, BAG_CLEANER)
    runtime(BREATH_MOCKS, BREATH)
    runtime('', COUNTDOWN)
    runtime(SWING_MOCKS, SWING)
    runtime(REMINDER_MOCKS, REMINDERS)
    runtime(DRUID_MOCKS, DRUID)
    runtime(ZONE_MOCKS, ZONES)
    runtime(SUPER_AH_MOCKS, SUPER_AH)
    runtime(GROUP_FINDER_MOCKS, GROUP_FINDER)
    if JSON:
        json.dump(REPORT.results, sys.stdout, indent=1)
        print()
    return 1 if REPORT.failures else 0


if __name__ == '__main__':
    sys.exit(main())
