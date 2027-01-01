-- Patch notes, newest first. The settings window shows them when the version beside its title is clicked, and a
-- blinking dot there marks notes this account hasn't opened yet (unless New Patch Dot is off).
-- Written at release time from the merged pull requests (.claude/skills/release); pull requests leave this file
-- alone. The newest entry's version must be the TOC's ## Version; tools/check.py checks it in CI.
-- Write for players: what changed in game, naming tweaks as the settings window does. One line per change.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST

-- Each entry: version, date (YYYY-MM-DD), an optional summary, optional highlights (the biggest changes, shown as
-- cards), and its changes as lists under new, changed and fixed. A change is a text, or a table:
--   { "text", title = "a title over the text", module = "XPTracker", path = { "page" }, setting = "key" }
-- with every field but the text optional (a title alone is fine too). A highlight is the same table, its title in the
-- accent; it isn't listed again under new. New features take a title, "Tweak: Feature" or a new tweak's name, over a
-- sentence or two; other changes are one line that starts with the tweak's name. Naming a module makes it a link to
-- that tweak's settings (its page at path, flashing the setting), so name one when it's about one tweak.
HST.patchNotes = {
    {
        version = "7.2.5", date = "2026-12-31",
        summary = "This update also includes the 7.2.4 fixes for Upgrade Spell Ranks and Better Ready Check.",
        changed = {
            { "Super Auction House: the Buy tab and command palette wait for a short pause in typing before looking up item suggestions.", module = "SuperAuctionHouse" },
            { "Super Auction House: leaving Below vendor or Disenchant stops loading items for that view.", module = "SuperAuctionHouse" },
        },
        fixed = {
            { "Auto-Sell: Keep Grey Gear now protects grey weapons and armor from Sell Leveling Clutter too.", module = "SellClutter", path = { "general" }, setting = "keepGreyGear" },
            { "Gear Upgrades: the quest reward arrow picks the bigger upgrade when several choices fill empty slots or replace gear with no useful stats.", module = "GearUpgrades", path = { "general" }, setting = "quests" },
            { "Consumable Macros: Feed Pet waits while quests are loading or hidden under collapsed headers so it won't use quest food.", module = "ConsumableMacros", path = { "general" }, setting = "pet" },
            { "Aura Alerts: a buff from another player no longer shows as missing just because combat hides it.", module = "AuraReminders" },
            { "Super Auction House: shopping lists count purchases from every tab while the items are still in your mail.", module = "SuperAuctionHouse" },
            { "Super Auction House: Scan on open runs the first time you open Upgrades on each visit.", module = "SuperAuctionHouse", path = { "upgrades" }, setting = "upgradesAutoScan" },
            { "Super Auction House: changing your selection while a purchase goes through no longer lets you spend past your Upgrades budget.", module = "SuperAuctionHouse", path = { "upgrades" }, setting = "upgradesTotalBudget" },
            { "Super Auction House: closing the bank or mailbox right after taking an item no longer counts it twice on an alt.", module = "SuperAuctionHouse" },
            { "Super Auction House: when the cheapest version of an item goes up in price, the item still shows the lowest price across all versions.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "7.2.4", date = "2026-12-27",
        fixed = {
            { "Upgrade Spell Ranks: in a stance or form, new spells go on the bar you see, not the one hidden behind it.", module = "SpellRanks" },
            { "Better Ready Check: shows first and last names on WoW Forever.", module = "ReadyCheck" },
        },
    },
    {
        version = "7.2.3", date = "2026-12-23",
        fixed = {
            { "Super Auction House: the ledger tells sales that look the same apart, so none is missed or counted twice.", module = "SuperAuctionHouse" },
            { "Super Auction House: Post Scan prices correctly when your rules pass over every auction, and right after you log in.", module = "SuperAuctionHouse" },
            { "Super Auction House: the undercut check keeps your auction when the others are under your Never post below price.", module = "SuperAuctionHouse" },
            { "Super Auction House: the close button works in combat, and the Desk no longer gets stuck reading prices.", module = "SuperAuctionHouse" },
            { "Super Auction House: less stutter in the Desk, the Buy and Craft tabs and at the end of a full scan.", module = "SuperAuctionHouse" },
            { "Group Finder: a smoother first search, and it follows profile changes.", module = "GroupFinder" },
            { "Gear Shift: an item the game refuses to equip no longer stays on your cursor.", module = "GearShift" },
            { "Gear Upgrades: a ring or trinket you already wear no longer shows as an upgrade for the other slot.", module = "GearUpgrades" },
            { "Alt Dashboard: mail counts stay right, also past 50 letters.", module = "AltDashboard" },
            { "Instance Tracker: on WoW Forever, the hourly count covers all your characters on the same ruleset.", module = "InstanceTracker" },
            { "Dungeon Timer: after a reset, clicking a boss targets the right one, and it follows the global bar texture.", module = "InstanceTracker" },
            { "Farm Tracker: its menu opens without a stall, and your session is kept when the game is slow to load your name.", module = "FarmTracker" },
            { "Death Recap: deaths are kept when the game is slow to load your name, and a test no longer stays under a real one.", module = "DeathRecap" },
            { "Campfire Helper: the fire and glow move again after being hidden.", module = "CampfireHelper" },
            { "Bags: a new bag is equipped once it has loaded, and the sort button stays after Alt+Z.", module = "BagTweaks" },
            { "Better Ready Check: names no longer stay gray when their class loads late.", module = "ReadyCheck" },
            { "Battleground Alerts: no more error on a countdown the game hides.", module = "BattlegroundAlerts" },
            "Windows closed while you drag them can be moved again, and shared profiles keep your column widths.",
        },
    },
    {
        version = "7.2.2", date = "2026-12-23",
        fixed = {
            { "Super Auction House: the cleanup in 7.2.0 could remove a real sale from your history. It can't any more, and with TradeSkillMaster those sales come back.", module = "SuperAuctionHouse" },
            { "Super Auction House: a price warning you never answered could post its item later, with the next warning you accepted.", module = "SuperAuctionHouse" },
            { "Super Auction House: one auction of your alt's no longer hides everyone else at the same price when you buy, post or check for undercuts.", module = "SuperAuctionHouse" },
            { "Super Auction House: groups sold to vendors only sell the exact item, never a soulbound or better version of it.", module = "SuperAuctionHouse" },
            { "Super Auction House: importing settings brings the Desk's layout along.", module = "SuperAuctionHouse" },
            { "Better Ready Check: weapon buffs that ran out go away, and letting go of the mouse off a name no longer sends the whisper.", module = "ReadyCheck" },
            { "Better Tooltips: guild notes no longer show twice in small guilds.", module = "Tooltip" },
            { "Gear Upgrades: the defense cap works, and marks in your bags always match what's in them.", module = "GearUpgrades" },
            { "UI & Bar Snapshots: all 30 character macros are restored, not just 18.", module = "BarSnapshot" },
        },
    },
    {
        version = "7.2.1", date = "2026-12-23",
        fixed = {
            { "Group Finder: it remembers what you pick for each character, instead of showing one character's dungeon and role on another. Your saved picks start fresh once.", module = "GroupFinder" },
        },
    },
    {
        version = "7.2.0", date = "2026-12-23",
        new = {
            { "Move, resize or hide anything on the Desk. Click Edit Desk at the bottom of the window; Reset layout puts it all back.",
                title = "Super Auction House: Edit Your Desk", module = "SuperAuctionHouse" },
            { "Pick on the Desk whether prices compare with the last 1, 3, 7 or 14 days. It starts at 1, and a new column always compares with the last 7.",
                title = "Super Auction House: Compare Any Days", module = "SuperAuctionHouse" },
            { "Flask and elixirs have a column each, with an icon for every elixir, so you can see who has a flask but no elixirs.",
                title = "Better Ready Check: Flask and Elixirs", module = "ReadyCheck" },
            { "Click a member to whisper them what they're missing: food, flask, elixirs or repairs.",
                title = "Better Ready Check: Whisper What's Missing", module = "ReadyCheck" },
            { "A column shows oils, stones, poisons and imbues, for group members who have Better Ready Check on too.",
                title = "Better Ready Check: Weapon Buffs", module = "ReadyCheck" },
        },
        changed = {
            { "Super Auction House: Quick now posts for 8 hours, and Fair and Protected for 24.", module = "SuperAuctionHouse" },
            { "Super Auction House: the Sell tab's bag list can be dragged out to half the window.", module = "SuperAuctionHouse" },
            { "Better Ready Check: leveling elixirs no longer count from level 55, and members who never answered keep the question mark.", module = "ReadyCheck" },
            "Patch notes: scroll down to read every release, so you see what you missed if you skipped one.",
            "Settings: the list of tweaks shows names only, and the CPU graph is off unless you turn it on.",
            "Simpler wording everywhere. Deal Radar is now Sniper, and Batch Post Scan is now Post Scan.",
        },
        fixed = {
            { "Super Auction House: with TradeSkillMaster, some sales counted twice and made your profit too high. The extra copies are removed.", module = "SuperAuctionHouse" },
            { "Super Auction House: the presets show how long auctions really last (2, 8 or 24 hours) and what the deposit costs.", module = "SuperAuctionHouse" },
            { "Super Auction House: columns fit right away when you switch the bag list between Icons and List.", module = "SuperAuctionHouse" },
            { "Better Tooltips: pointing at a guildmate no longer reads your whole guild roster at once, which could stutter in a big guild.", module = "Tooltip" },
            { "Better Ready Check: one buff the game hides no longer hides all of a member's buffs.", module = "ReadyCheck" },
            { "Better Ready Check: rum no longer counts as food. Juju Guile, Might of Stormwind and three foods now count.", module = "ReadyCheck" },
        },
    },
    {
        version = "7.1.0", date = "2026-12-22",
        new = {
            { "When someone offers you a resurrection, the death panel and its bigger Accept button glow gold, a sound plays and your taskbar flashes, and again with 10 seconds left. Try it with /hst death res.",
                title = "Death Recap: Resurrection Alert", module = "DeathRecap", setting = "resGlow" },
        },
    },
    {
        version = "7.0.6", date = "2026-12-22",
        fixed = {
            { "Setup wizard: no set of tweaks turns on Death Recap any more. It stays off until you turn it on.", module = "DeathRecap" },
        },
    },
    {
        version = "7.0.5", date = "2026-12-22",
        fixed = {
            { "Flight Timer: the countdown on routes you haven't flown yet is accurate, usually to the second. It ran out a few seconds early.", module = "FlightTimer" },
        },
    },
    {
        version = "7.0.4", date = "2026-12-22",
        fixed = {
            { "Flight Timer: direct flights no longer show a \"no stops\" box.", module = "FlightTimer" },
        },
    },
    {
        version = "7.0.3", date = "2026-12-22",
        fixed = {
            { "Super Auction House: Batch Post Scan no longer skips gear and recipes the game is still loading, and shows damaged gear that needs repair.", module = "SuperAuctionHouse" },
            { "Super Auction House: the Quick preset passes over auctions cheap enough to buy and resell instead of matching them, which could list an item for 1c.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "7.0.2", date = "2026-12-22",
        changed = {
            { "Loot: the loot window is a plain dark box by default. The burnt page is still there under Window > Style.", module = "LootWindow" },
        },
        fixed = {
            { "Flight Timer: the timer always goes away when you land, even with the game in the background.", module = "FlightTimer" },
            { "Flight Timer: a direct flight says it has no stops, instead of leaving out the get off button.", module = "FlightTimer" },
            { "Super Auction House: prices are no longer cut off with \"...\" when money shows as coin icons.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "7.0.1", date = "2026-12-21",
        fixed = {
            { "Super Auction House: the Desk's profit chart shows a minus sign for losses.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "7.0.0", date = "2026-12-21",
        highlights = {
            { "Opens on the Desk: your gold, auctions, mail and 30-day profit, with deals and price moves across the market. Post Scan prices your whole bag by your rules and posts it one key press at a time.",
                title = "Super Auction House, Rebuilt", module = "SuperAuctionHouse" },
            { "Shows your flight with every stop on the way and a countdown to landing, even on a route you've never flown. One click gets you off at the next stop. It starts off.",
                title = "Flight Timer", module = "FlightTimer" },
            { "Shows what killed you, the hits and heals before it and the defensives you had ready. Its panel can replace the game's death dialog. It starts off.",
                title = "Death Recap", module = "DeathRecap" },
            { "Every character's gold, rested XP, profession cooldowns, expiring mail and raid lockouts in one window. Open it with /hst alts. It starts off.",
                title = "Alt Dashboard", module = "AltDashboard" },
        },
        new = {
            { "Saves your action bars, keybinds and character macros by name, to load on another spec or character or share as text. Backs up your Edit Mode layouts too. It starts off.",
                title = "UI & Bar Snapshots", module = "BarSnapshot" },
            { "Keeps a pointer on screen while you turn the camera. Can outline the cursor itself, add a glow or ring around it, and show rings that fill with your global cooldown and casts. It starts off.",
                title = "Better Cursor", module = "BetterCursor" },
            { "Drag the Escape menu anywhere and scale it. It opens where you left it. It starts off.",
                title = "Game Menu", module = "GameMenu" },
            { "Checks your auctions against the live listings and your rules, and finds the ones worth cancelling to post again. Each press cancels one.",
                title = "Super Auction House: Cancel Scan", module = "SuperAuctionHouse" },
            { "Press Ctrl+K and type to open a tab, start a scan, find a shopping list or look up any item with a saved price.",
                title = "Super Auction House: Command Palette", module = "SuperAuctionHouse", setting = "keyPalette" },
            { "Finds gear upgrades within a budget, scored with Gear Upgrades' stat weights, and buys them one click at a time. Off until you turn on \"Upgrades tab\".",
                title = "Super Auction House: Upgrades Tab", module = "SuperAuctionHouse", setting = "upgrades" },
            { "With TradeSkillMaster installed, prices come from it first, and its sales and purchases are added to your Ledger. Turn off \"TSM mode\" to put your own prices first.",
                title = "Super Auction House: TSM Prices", module = "SuperAuctionHouse", setting = "tsmMode" },
            { "Drag the line between two column headers to size a column in Super Auction House, Group Finder and Instance Tracker. Double-click it to reset.",
                title = "Resizable Columns" },
            { "Pick a theme and a set of tweaks to start with. Open it any time with /hst welcome.",
                title = "Setup Wizard" },
            { "Every tweak's page has Export and Import, so you can share one tweak and leave the rest alone. Profile strings can carry which tweaks are on.",
                title = "Share a Tweak" },
            { "Click one of this addon's frames in Edit Mode, then move it with the arrow keys, or 10 at a time with Shift.",
                title = "Edit Mode Nudging" },
            { "Right-click the minimap button for a menu of the windows you have on.",
                title = "Quick Windows" },
        },
        changed = {
            "Many small tweaks are now part of bigger ones. They keep their settings, and what you had off stays off.",
            { "Aura Alerts: the new name for Aura Reminders, now with Aura Sounds and Windfury Sound.", module = "AuraReminders" },
            { "Instance Tracker: now includes Dungeon Timer.", module = "InstanceTracker" },
            { "Battlegrounds: the new name for Battleground Alerts, now with Better Battleground Countdown and Auto Release in Battlegrounds.", module = "BattlegroundAlerts" },
            { "Loot: the new name for Loot Window, now with Fast Loot and Movable Loot Rolls.", module = "LootWindow" },
            { "Auto-Sell: the new name for Sell Clutter Automatically, now with Sell Junk Automatically.", module = "SellClutter" },
            { "Quest & NPC Automation: the new name for Auto Accept & Turn In Quests, now with Skip NPC Chat.", module = "AutoQuests" },
            { "Auto-Accept: Auto Accept Summons and Auto Accept Resurrection in one tweak.", module = "AutoAccept" },
            { "Auto-Decline: the six Auto-Decline tweaks in one.", module = "AutoDecline" },
            { "Mail: the new name for Mail Expiry & Alt List, now with Mail Gold Guard.", module = "MailHelper" },
            { "Chat Filters: the new name for Chat Spam Filter, now with Hide Warlock Pet Chatter.", module = "ChatFilter" },
            { "Bags: the new name for Bag Tweaks, now with Auto-Equip Bags.", module = "BagTweaks" },
            { "Game Settings: now includes Hide Ghost Effect and Quest Item Sparkle. Edit Mode backups moved to UI & Bar Snapshots, and console settings are no longer backed up.", module = "GameSettings" },
            { "Mute Custom Sounds: now includes Mute Mount Sounds.", module = "MuteCustomSounds" },
            { "XP Tracker: now includes Kills to Level, which works with the bar off.", module = "XPTracker" },
            "The minimap button is no longer a tweak: show or hide it from the settings window's cog.",
            "Removed Auto-Invite Customers, Faction Tracker, Hide Issue Reporter, Quest XP in Quest Log and Zone Levels on World Map.",
            "Tweaks are in eight categories instead of ten, setting rows are more compact, and the patch notes have a new page.",
            { "Super Auction House: the tabs are now Desk, Buy, Sell, Auctions, Craft and Ledger.", module = "SuperAuctionHouse" },
            { "Super Auction House: the Sell tab opens on Batch Post Scan. Choose Single Item under \"Sell tab opens on\".", module = "SuperAuctionHouse", setting = "sellOpens" },
            { "Super Auction House: Skip is now Tab instead of Shift+Space, and buttons show the key that presses them.", module = "SuperAuctionHouse", setting = "keySkip" },
            { "Super Auction House: prices always show every coin, such as 19g 00s 00c.", module = "SuperAuctionHouse" },
            { "Super Auction House: the leveling paths for Tailoring, Blacksmithing, Engineering and First Aid follow the latest guides.", module = "SuperAuctionHouse" },
            { "Enemy Alerter: new alert sounds. It no longer alerts when an enemy goes into stealth.", module = "EnemyAlerter" },
            { "Screenshot Level-Ups: starts off for new players. If you had it on, it stays on.", module = "LevelUpScreenshot" },
        },
        fixed = {
            { "Group Finder: Enter in the Who box sends the search, and you can search during combat.", module = "GroupFinder" },
            { "Super Auction House: saved prices and sales are no longer split up when WoW Forever moves you to another shard.", module = "SuperAuctionHouse" },
            { "Super Auction House: a sold stack of materials could count for more than it sold for.", module = "SuperAuctionHouse" },
            { "Super Auction House: with \"Open on\" set to the game's window, its button could open an empty window.", module = "SuperAuctionHouse", setting = "openOn" },
            { "Super Auction House: the game's auction house could show faintly behind the window.", module = "SuperAuctionHouse" },
            { "Super Auction House: its button on the game's window is now a tab that doesn't cover other addons' tabs.", module = "SuperAuctionHouse" },
            { "Mail: alts could be missing from the alt list on WoW Forever.", module = "MailHelper" },
            "Resizing the settings window is much smoother.",
        },
    },
    {
        version = "6.6.2", date = "2026-12-15",
        fixed = {
            { "Enemy Alerter: \"Off in cities and inns\" now also pauses in neutral towns and sanctuaries (Gadgetzan, Booty Bay, Ratchet, Everlook, Cenarion Hold, Light's Hope Chapel and the rest).", module = "EnemyAlerter", setting = "resting" },
        },
    },
    {
        version = "6.6.1", date = "2026-12-15",
        changed = {
            "Patch Notes: patch releases now fold into their minor release in game so hotfixes don't hide a bigger update's notes, and the New Patch Dot only blinks for major and minor updates.",
            "Less work in the background for Sell Clutter Automatically, Bag Cleaner, Better Tooltips and Super Auction House.",
        },
        fixed = {
            { "Loot Window: items and money picked up while auto-looting or looting quickly no longer go missing from the loot list.", module = "Loot" },
            { "Bag Cleaner: bags stay in sync when items move or bags fill up.", module = "BagCleaner" },
            { "Dungeon Timer: cached boss and wing text updates reliably during a run.", module = "DungeonTimer" },
            { "Super Auction House: fixed stale item tooltips, watchlist updates and mail tracking edge cases.", module = "SuperAuctionHouse" },
            "Hiding the UI (Alt+Z) or entering a cinematic no longer closes or resets open addon windows.",
        },
    },
    {
        version = "6.6.0", date = "2026-12-14",
        highlights = {
            { "Lists the enemy players near you and alerts you when one shows up, goes into stealth or is on your Kill on sight list. Click a row to target the player, or right-click it to put them on Kill on sight, ignore them or add a note. It starts off.",
                title = "Enemy Alerter", module = "EnemyAlerter" },
        },
        new = {
            { "/hft shows or hides the panel, and there's a \"Hide the panel\" setting. The session keeps counting while it's hidden.",
                title = "Farm Tracker: Hide the Panel", module = "FarmTracker", setting = "hidden" },
        },
        changed = {
            { "Better Ready Check: warriors and rogues no longer show Blessing of Wisdom as missing, and priests, mages and warlocks no longer show Blessing of Might.", module = "ReadyCheck" },
            { "Super Auction House: what you bought with Buy Next is remembered until you take it from your mail, so a list doesn't offer it again.", module = "SuperAuctionHouse" },
            "Shorter descriptions for 24 tweaks.",
            "Less work in the background for Sell Clutter, Bag Cleaner, Loot Window, XP Tracker, Better Ready Check and Super Auction House.",
        },
        fixed = {
            { "Better Ready Check: a check could stay open when the game didn't say how long it runs, and a row could show the buffs of the member who had it before.", module = "ReadyCheck" },
            { "Super Auction House: \"Ignore auctions with less time left than\" now works for materials.", module = "SuperAuctionHouse" },
            { "Super Auction House: \"Could post at\" is rounded the way it posts and respects the rule's maximum.", module = "SuperAuctionHouse" },
            { "Super Auction House: the Sniper stopped when you picked another source between passes.", module = "SuperAuctionHouse" },
            { "Super Auction House: the craft key stayed bound after closing professions in combat, and the queue's target boxes overwrote what you typed.", module = "SuperAuctionHouse" },
            { "Super Auction House: a post could be reported as refused after an unrelated auction house error.", module = "SuperAuctionHouse" },
            { "Campfire Helper: timers follow a camp buff that refreshes in place.", module = "CampfireHelper" },
            { "Group Finder: My Listing stayed on \"posting\" after a listing failed.", module = "GroupFinder" },
            { "XP Tracker: completed quest XP shows as unknown on WoW Forever without Questie, not 0.", module = "XPTracker" },
            { "Rep Tracker: the session readout showed the last session's gain right after turning the tweak on.", module = "RepTracker" },
        },
    },
    {
        version = "6.5.0", date = "2026-12-13",
        changed = {
            { "Better Ready Check: click the window's title to minimize it.", module = "ReadyCheck" },
        },
    },
    {
        version = "6.4.0", date = "2026-12-12",
        changed = {
            { "Farm Tracker: loot counts at its auction price when that's higher than its vendor price, and Common and better loot now does so by default.", module = "FarmTracker" },
            { "Farm Tracker: auction prices can also come from TradeSkillMaster.", module = "FarmTracker" },
        },
    },
    {
        version = "6.3.0", date = "2026-12-09",
        highlights = {
            { "When a ready check starts, shows each member's answer, food, flask and raid buffs, with how many are missing each. Click a column to say who's missing it in chat. It starts off.",
                title = "Better Ready Check", module = "ReadyCheck" },
        },
    },
    {
        version = "6.2.0", date = "2026-12-09",
        highlights = {
            { "Shows your farming session on screen: mobs killed, items looted, quest and looted gold, what the loot is worth and gold an hour. Right-click it for your stats by day and zone. It starts off.",
                title = "Farm Tracker", module = "FarmTracker" },
        },
        fixed = {
            { "Group Finder: a /who result no longer causes a blocked action error.", module = "GroupFinder" },
            { "Dungeon Timer: text with no outline has a drop shadow.", module = "DungeonTimer" },
        },
    },
    {
        version = "6.1.0", date = "2026-12-07",
        new = {
            { "Filter by class, by the role a group needs or a player plays, and by playstyle, with icon buttons. Click a section's header to fold it away.",
                title = "Group Finder: Icon Filters", module = "GroupFinder" },
            { "Shows only groups that aren't full, have room for a role your class can take, and run something for your level.",
                title = "Group Finder: Groups I Can Join", module = "GroupFinder" },
        },
        changed = {
            { "Group Finder: activities show their dungeon or raid icon. Click the icon to pick the activity.", module = "GroupFinder" },
            { "Group Finder: group rows show where the group is, and \"Clear filters\" turns every filter off.", module = "GroupFinder" },
            { "Group Finder: Whisper and Invite are icons on the row you point at.", module = "GroupFinder" },
            { "Group Finder: searches again when you open it after your group changed.", module = "GroupFinder" },
            "Close and clear buttons are an X in a circle, and title bar close buttons are as big as the cog beside them.",
        },
        fixed = {
            { "Group Finder: you can write a note when you list your group.", module = "GroupFinder" },
            { "Group Finder: activities you picked stay picked when your listing updates.", module = "GroupFinder" },
            { "Consumable Macros: Feed Pet no longer feeds your pet food a quest in your log asks for.", module = "ConsumableMacros" },
        },
    },
    {
        version = "6.0.0", date = "2026-12-06",
        new = {
            { "In Scarlet Monastery, Blackrock Spire, Stratholme and Dire Maul, the timer shows the wing you're in, with its name and bosses, and keeps a best time for each wing.",
                title = "Dungeon Timer: Wings", module = "DungeonTimer" },
            { "A bar under the clock fills as the bosses die. Choose its texture and border.",
                title = "Dungeon Timer: Progress Bar", module = "DungeonTimer", setting = "showBar" },
            { "Says in chat when a place under the hourly limit frees, after the game says you've entered too many instances.",
                title = "Instance Tracker: Free Place Alerts", module = "InstanceTracker", setting = "sayFree" },
            { "As the group's leader, resetting instances tells your group.",
                title = "Instance Tracker: Tell the Group About Resets", module = "InstanceTracker", setting = "sayReset" },
            { "Mutes hammering on anvils, the smiths' in town too.",
                title = "Mute Custom Sounds: Anvils", module = "MuteCustomSounds", setting = "anvil" },
        },
        changed = {
            { "Instance Tracker: every time you go in alive, or log in inside, counts as a new instance; only a /reload or a corpse run continues a run.", module = "InstanceTracker" },
            { "Instance Tracker: the daily limit is gone, as the game no longer has one, and 40-man raids don't count toward the hourly limit.", module = "InstanceTracker" },
            { "Instance Tracker: leaving says how many more runs to the next level and the XP per kill, and the window shows when each run frees its place and the group's average level.", module = "InstanceTracker" },
            { "Dungeon Timer: choose the font and outline. \"Bosses killed\" is a setting, and \"Deaths\" and \"Hide the quest tracker during a run\" now start off.", module = "DungeonTimer" },
            "Chat lines from Super Tweaks start with HST.",
            "Right-Click Guild Invite is removed.",
        },
        fixed = {
            { "Group Finder: a raid's member count no longer overlaps its role icons.", module = "GroupFinder" },
        },
    },
    {
        version = "5.6.0", date = "2026-12-06",
        new = {
            { "Confirms Need, Greed and Disenchant rolls on bind-on-pickup items without asking.",
                title = "Fast Loot: Skip the Bind Confirmation on Rolls", module = "FastLoot", setting = "rollBind" },
        },
    },
    {
        version = "5.5.0", date = "2026-12-05",
        highlights = {
            { "Keeps your screen in color while you're dead or a ghost.",
                title = "Hide Ghost Effect", module = "HideGhostEffect" },
        },
    },
    {
        version = "5.4.0", date = "2026-12-02",
        changed = {
            { "Gear Shift shows a check or an X over a slot with a queue, for whether its queue is on. Right-click the slot to turn it on or off.", module = "GearShift" },
            { "Gear Shift hides empty slots when nothing in your bags fits them, and the set button when you have no gear sets.", module = "GearShift" },
        },
    },
    {
        version = "5.3.0", date = "2026-12-01",
        new = {
            "Settings window: \"Bar texture\" sets one texture for every tweak's bars. Each tweak's texture list has a Global choice, and \"Use on every tweak\" sets them all to it.",
        },
        changed = {
            { "Campfire Helper's bar uses the global bar texture.", module = "CampfireHelper" },
        },
    },
    {
        version = "5.2.0", date = "2026-11-29",
        changed = {
            { "Dungeon Timer: right-click the timer out of combat to reset the run.", module = "DungeonTimer" },
            { "Dungeon Timer: in Blackrock Spire, Stratholme, Dire Maul and Scarlet Monastery, every boss of the wing you're running shows once one of them dies.", module = "DungeonTimer" },
        },
        fixed = {
            { "Auto Release in Battlegrounds no longer sometimes leaves you dead: a release the game turns down is tried again.", module = "AutoReleasePvP" },
        },
        highlights = {
            { "Replaces the game's countdown bar, for the battleground gates and for /countdown, with one in your own look that changes color as it runs out. Move it in Edit Mode. It starts off.",
                title = "Better Battleground Countdown", module = "BattlegroundCountdown" },
            { "Plays a sound each time you get an extra attack, such as Windfury or Hand of Justice: a lightsaber swing, or a sound you pick. It starts off.",
                title = "Windfury Sound", module = "WindfurySound" },
        },
    },
    {
        version = "5.1.0", date = "2026-11-28",
        changed = {
            { "Gear Shift: a new \"Show only on mouseover\" setting hides the bar until you hover it.", module = "GearShift" },
        },
    },
    {
        version = "5.0.1", date = "2026-11-28",
        changed = {
            { "Gear Upgrades shows just the percent change, in green or red.", module = "GearUpgrades" },
        },
        fixed = {
            { "Gear Upgrades reads crit and hit that's only for melee and ranged attacks or only for spells, and attack power with a condition after it, such as on Blackhand's Breadth and Cleansed Vilebranch Medallion.", module = "GearUpgrades" },
            { "Gear Upgrades shows \"Upgrade\" instead of \"Empty slot\" when your stat weights give nothing for the item you wear.", module = "GearUpgrades" },
        },
    },
    {
        version = "5.0.0", date = "2026-11-27",
        changed = {
            { "Gear Upgrades: rings and trinkets show how they compare with each one you wear.", module = "GearUpgrades" },
            "Legacy Tracker, Bank Helper and Loot Roll Tracker are removed.",
        },
        fixed = {
            { "Gear Upgrades: items that list healing and spell damage on one line count both.", module = "GearUpgrades" },
            { "Instance Tracker: the tiles along the top of the window no longer overlap the first time it opens.", module = "InstanceTracker" },
        },
        highlights = {
            { "Hovering a zone on the world map shows its level range beside its name, colored for your level. It starts off.",
                title = "Zone Levels on World Map", module = "ZoneLevels" },
        },
    },
    {
        version = "4.16.0", date = "2026-11-27",
        changed = {
            { "Better Scrolling Combat Text: \"Overpower!\" shows when a mob dodges you in any stance, not only in Battle Stance.", module = "CombatText" },
        },
        highlights = {
            { "Shows the Overpower icon and plays a sound when a mob dodges you, in any stance, on screen, on the mob's nameplate or only in the combat text. Choose its glow, border and sound. For warriors. It starts off.",
                title = "Overpower Alert", module = "OverpowerAlert" },
        },
    },
    {
        version = "4.15.0", date = "2026-11-24",
        changed = {
            { "Dungeon Timer: killed bosses are greyed out.", module = "DungeonTimer" },
        },
        fixed = {
            { "Instance Tracker: coming back into an instance alive continues the run on WoW Forever, unless it was reset.", module = "InstanceTracker" },
            { "Dungeon Timer: coming back into an instance continues the run, unless it was reset.", module = "DungeonTimer" },
            { "Dungeon Timer: \"Align the name and clock\" now moves the instance name too.", module = "DungeonTimer" },
        },
    },
    {
        version = "4.14.0", date = "2026-11-24",
        changed = {
            { "Dungeon Timer: new \"Width\", \"Height\" and \"Align the name and clock\" settings. With a height, bosses already killed make room first.", module = "DungeonTimer" },
            { "Dungeon Timer: click a boss's name to target it.", module = "DungeonTimer" },
        },
    },
    {
        version = "4.13.0", date = "2026-11-24",
        highlights = {
            { "A reputation bar for the faction you track, with what you've gained this session and the time to your next standing. Move it in Edit Mode. It starts off.",
                title = "Rep Tracker", module = "RepTracker" },
            { "Times your dungeon and raid runs boss by boss against your best, with your deaths, the gold you looted and what your loot is worth. It starts off.",
                title = "Dungeon Timer", module = "DungeonTimer" },
            { "Groups and single items can have posting rules: a minimum, normal and maximum price, what to do below your minimum, duration, starting bid, and how many to keep on sale and in your bags. Prices can be formulas, such as \"usual * 80%\".",
                title = "Super Auction House: Posting Rules", module = "SuperAuctionHouse" },
            { "A Sniper view in Shopping keeps searching for auctions at or under your prices. Crafting has its own tab, with a queue of recipes to keep in stock and a key to craft the next one.",
                title = "Super Auction House: Sniper and Crafting Queue", module = "SuperAuctionHouse" },
        },
        new = {
            { "Lists gear worth more as materials, and disenchants it one click at a time.",
                title = "Super Auction House: Disenchant", module = "SuperAuctionHouse" },
            { "Tooltips can show how many your other characters have, and shopping lists can count their items as yours.",
                title = "Super Auction House: Other Characters", module = "SuperAuctionHouse" },
            { "The Auctions tab marks auctions priced low, and Cancel Next takes them so you can post them for more.",
                title = "Super Auction House: Priced Low", module = "SuperAuctionHouse" },
            { "A group's rules can mail it to a character through Mail Expiry & Alt List, or sell it to vendors.",
                title = "Super Auction House: Mail and Vendor Rules", module = "SuperAuctionHouse" },
        },
        changed = {
            { "Super Auction House: dropdowns are easier to see, buttons show their keys, and the Shopping side panel's view is picked from a dropdown.", module = "SuperAuctionHouse" },
            { "Super Auction House: list alerts and the Sniper count searches by part of a name, and ones priced with a formula.", module = "SuperAuctionHouse" },
            { "Group Finder: picking an activity the last search didn't cover searches for it.", module = "GroupFinder" },
            { "Better Scrolling Combat Text: \"Off\" for enemy damage also hides the game's own damage numbers.", module = "CombatText" },
            "Settings that do nothing while their parent setting is off are greyed out, section names match across tweaks, and sound buttons all say \"Play sample\".",
            "Previews no longer have captions under them, and tweak summaries are shorter.",
            "Quest Item Button, Chat Spam Filter, Gear Upgrades, XP Tracker, Instance Tracker and Mail Expiry & Alt List do less work.",
        },
        fixed = {
            { "Super Auction House: \"Price for the whole stack\" and prices on vendor and auction listing tooltips now work.", module = "SuperAuctionHouse" },
            { "Super Auction House: small windows no longer cut off or overlap the Selling tab's buttons, the cards or the Auctions table.", module = "SuperAuctionHouse" },
            { "Super Auction House: taking auction mail stops with a message when the game won't hand a letter over.", module = "SuperAuctionHouse" },
            { "Group Finder: groups whose leader's name arrives late are listed again.", module = "GroupFinder" },
            { "Instance Tracker: counts a kill when the game hides the XP message, and keeps the run when the game can't report the instance for a moment.", module = "InstanceTracker" },
            { "Gear Upgrades counts lines like \"+10 Fire Resistance\" and \"+20 Fire Spell Damage\".", module = "GearUpgrades" },
            { "Aura Reminders no longer shows reminders while it's off.", module = "AuraReminders" },
            { "Gear Shift: an item swapped out from the menu can be picked again, a swap waiting for the fight to end isn't lost while you hold an item, situations work with the bar hidden, and profile strings keep every slot.", module = "GearShift" },
            "Importing a profile string can no longer break the Loot Window's background color.",
            { "Auto-Invite Customers no longer invites someone who's already in your group.", module = "AutoInvite" },
            { "Restock at Vendors no longer repeats the low ammo warning while you drag \"Warn below (ammo left)\".", module = "Restock" },
            { "Better Breath Meter shows a timer that was already running at its real value after a loading screen.", module = "BreathMeter" },
            { "Appearance Collector no longer keeps asking for an item the game can't load.", module = "Appearances" },
            { "Minimap Button: the settings preview follows the button when you drag it.", module = "MinimapButton" },
            { "Instance Tracker's \"Clear history\" confirmation reads correctly.", module = "InstanceTracker" },
            "Settings search says \"1 more setting matches\" when there's one.",
        },
    },
    {
        version = "4.12.0", date = "2026-11-22",
        highlights = {
            { "A box beside the group loot rolls lists who chose Need, Greed or Pass on each item as they choose, then their rolls and the winner. Move it in Edit Mode. It starts off.",
                title = "Loot Roll Tracker", module = "LootRollTracker" },
        },
    },
    {
        version = "4.11.2", date = "2026-11-22",
        fixed = {
            { "Group Finder: the Find tab lists every group again, not only a couple.", module = "GroupFinder" },
            { "Auto-Decline Party Invites: friends and guildmates are let through by character again, not only by name.", module = "BlockPartyInvites" },
        },
    },
    {
        version = "4.11.1", date = "2026-11-19",
        fixed = {
            { "Gear Shift: gear the game refuses to swap, such as a mount's trinket when a fight starts as you dismount, now swaps once it can.", module = "GearShift" },
        },
    },
    {
        version = "4.11.0", date = "2026-11-17",
        new = {
            { "A button on the bar switches to your other talent spec. Name each spec and pick its icon on the Specs page.",
                title = "Gear Shift: Spec Button", module = "GearShift", path = { "specs" } },
        },
    },
    {
        version = "4.10.0", date = "2026-11-17",
        new = {
            { "Point at a tweak in the settings window and click the pin beside its switch. Pinned tweaks show first, in their own Pinned category.",
                title = "Settings: Pinned Tweaks" },
            { "Text around the bar is grey, with its numbers in your class color, rested numbers in blue and quest numbers in orange. Choose the colors on the Text page.",
                title = "XP Tracker: Colored Numbers", module = "XPTracker", path = { "fonts" }, setting = "numberClassColor" },
        },
        fixed = {
            { "Aura Reminders: the \"Out of melee range\" reminder now shows when your target is out of melee range.", module = "AuraReminders" },
        },
    },
    {
        version = "4.9.0", date = "2026-11-17",
        new = {
            { "Buttons above the inbox take your auction sales, your returns, or both. Purchases stay in the mailbox.",
                title = "Super Auction House: Take Sales and Returns", module = "SuperAuctionHouse" },
        },
        changed = {
            { "Gear Upgrades: the Fury scale uses Sixty Upgrades' Fury weights.", module = "GearUpgrades", path = { "scales" } },
        },
        fixed = {
            { "Gear Upgrades: upgrade arrows show in EllesmereUI Bags, at the bottom right.", module = "GearUpgrades" },
        },
    },
    {
        version = "4.8.0", date = "2026-11-16",
        new = {
            { "A reminder that shows in combat while your target is out of reach of your melee attacks, after a wait you choose.",
                title = "Aura Reminders: Out of Melee Range", module = "AuraReminders" },
        },
        fixed = {
            { "Guild Message Popup: no longer causes an \"Interface action failed\" message in combat.", module = "GuildMOTD" },
        },
    },
    {
        version = "4.7.3", date = "2026-11-16",
        fixed = {
            { "Group Finder: the Who tab shows the players it found.", module = "GroupFinder" },
        },
    },
    {
        version = "4.7.2", date = "2026-11-16",
        fixed = {
            { "Group Finder: the Who tab no longer stays empty, and its searches work.", module = "GroupFinder" },
            { "Aura Reminders: a buff someone else cast on you, such as a stronger Battle Shout, no longer shows as missing.", module = "AuraReminders" },
            { "Aura Reminders: a buff's group version counts, such as Gift of the Wild for a Mark of the Wild reminder.", module = "AuraReminders" },
        },
    },
    {
        version = "4.7.1", date = "2026-11-15",
        fixed = {
            { "Group Finder: the Who tab's searches work again.", module = "GroupFinder" },
        },
    },
    {
        version = "4.7.0", date = "2026-11-15",
        new = {
            { "The Recipes view lists a 1-300 leveling path for each crafting profession, with what each step costs. Click a step, or Everything, to search its materials and buy them with Buy Next.",
                title = "Super Auction House: Leveling Plans", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "4.6.1", date = "2026-11-15",
        fixed = {
            { "Super Auction House: shift-clicking a saved price links the item in chat instead of typing \"item:871\".", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "4.6.0", date = "2026-11-15",
        highlights = {
            { "A new Looking For Group window. Find groups and players by the role they need, playstyle and activity, see every member's class, role and level, whisper or invite in one click, list yourself or your group, and run /who with quick filters. It starts off.",
                title = "Group Finder", module = "GroupFinder" },
        },
        changed = {
            "Super Auction House and Instance Tracker: clicking outside a dialog closes it.",
            "Super Auction House, Loot Window and the settings window: every close and clear button uses the same X.",
        },
        fixed = {
            { "Gear Shift: its buttons can be pointed at and clicked when the bar sits next to your action bars.", module = "GearShift" },
        },
    },
    {
        version = "4.5.0", date = "2026-11-15",
        new = {
            { "Choose which way its menus open, set the bar's opacity, and turn off or restyle the cooldown numbers: font, size, outline and color.",
                title = "Gear Shift: Menu Direction, Opacity and Cooldown Text", module = "GearShift" },
        },
    },
    {
        version = "4.4.0", date = "2026-11-15",
        highlights = {
            { "Item tooltips show how much an item would improve on your gear, scored with stat weights for your talents. Hit, expertise and defense caps are counted from your own stats, and upgrades in your bags and the best quest reward get a green arrow. It starts off.",
                title = "Gear Upgrades", module = "GearUpgrades" },
        },
        new = {
            { "Built-in stat weights for every spec. Edit them stat by stat, or import and export your own.",
                title = "Gear Upgrades: Stat Weights", module = "GearUpgrades", path = { "scales" } },
        },
        changed = {
            "The settings window groups tweaks into new categories: Leveling, Quests, Combat, Gear & Bags, Loot & Vendors, Dungeons & PvP, Accept & Decline, Chat, Guild & Mail, Interface and Sound.",
        },
    },
    {
        version = "4.3.2", date = "2026-11-14",
        fixed = {
            { "Super Auction House: Glove Enchants and Gloves show in English in the Recipes list.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "4.3.1", date = "2026-11-14",
        fixed = {
            { "Gear Shift: mount gear comes off after every kind of dismount, including gathering and opening things.", module = "GearShift" },
        },
    },
    {
        version = "4.3.0", date = "2026-11-14",
        highlights = {
            { "A new Recipes view in the Shopping tab lists every recipe and enchant with what its materials cost. Click one to search its materials, then buy them with Buy Next.",
                title = "Super Auction House: Recipes", module = "SuperAuctionHouse" },
        },
        fixed = {
            { "Gear Shift: charging off your mount swaps your mount gear back before the fight starts.", module = "GearShift" },
        },
    },
    {
        version = "4.2.0", date = "2026-11-13",
        highlights = {
            { "Invites and whispers players who ask in trade chat for a portal, an enchant or a craft you offer.",
                title = "Auto-Invite Customers", module = "AutoInvite" },
        },
        changed = {
            { "Super Auction House: posts for 8 hours by default.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "4.1.0", date = "2026-11-13",
        highlights = {
            { "A bar of your gear slots: hover one to swap in another item from your bags, queue trinkets so the next ready one goes on, and put on gear when you mount, swim, eat or rest.",
                title = "Gear Shift", module = "GearShift" },
        },
    },
    {
        version = "4.0.0", date = "2026-11-13",
        highlights = {
            { "Buy a shopping list one key press at a time, see price charts on the buy screen and on each item's page, and keep a watchlist that tells you when a price drops.",
                title = "Super Auction House: Buy Next, Charts and Watchlist", module = "SuperAuctionHouse" },
            { "Blinks your own text when a buff is missing or running out, or a proc is up.",
                title = "Aura Reminders", module = "AuraReminders" },
            { "Hides what warlock pets say, in chat and over their heads.",
                title = "Hide Warlock Pet Chatter", module = "PetChatter" },
        },
        new = {
            { "Type limits with a name, such as \"ore <50s\" or \"x40\", and remove them as chips. The Shopping tab opens on your recent searches, lists and watched items, and the buy screen can buy everything up to a price.",
                title = "Super Auction House: Shopping", module = "SuperAuctionHouse" },
            { "\"Never post below\", \"Keep N on sale\", \"Like last time\" and a list view.",
                title = "Super Auction House: Selling", module = "SuperAuctionHouse" },
            { "Undercut, Expiring, Sold and With bids views, bids, and cancel all of an item. The tab opens away from an auction house too.",
                title = "Super Auction House: Auctions", module = "SuperAuctionHouse" },
            { "Says in chat when an auction sells, and at login what ended while you were away.",
                title = "Super Auction House: Sold Alerts", module = "SuperAuctionHouse" },
            { "History adds flips and net worth. The Prices tab adds a market browser, quick scans, smart lists and Recipes.",
                title = "Super Auction House: History and Prices", module = "SuperAuctionHouse" },
            { "Tooltips show the best price and the change from the usual price, and a recipe's own price apart from what it makes.",
                title = "Super Auction House: Tooltips", module = "SuperAuctionHouse" },
            { "Sell Junk, Sell Clutter, Bag Cleaner, Instance Tracker and Quest Reward Value can use Super Auction House's prices, each with its own setting, off at first.",
                title = "Auction Prices in Other Tweaks" },
            { "\"Send a Selling group\" fills a letter with that group's items.",
                title = "Mail Expiry & Alt List: Send a Selling Group", module = "MailHelper" },
        },
        changed = {
            "Group Finder Whispers is removed.",
        },
    },
    {
        version = "3.12.1", date = "2026-11-12",
        fixed = {
            { "Better Tooltips: \"Class after level\" no longer stops working on a player's tooltip, such as your own, after it redraws.",
                module = "Tooltip", path = { "lines" }, setting = "classFirst" },
        },
    },
    {
        version = "3.12.0", date = "2026-11-12",
        new = {
            { "A player's class shows after their level, with their race on the line under it. Turn it off with \"Class after level\".",
                title = "Better Tooltips: Class After Level", module = "Tooltip", path = { "lines" }, setting = "classFirst" },
        },
    },
    {
        version = "3.11.0", date = "2026-11-11",
        new = {
            { "The Shopping tab's sidebar has a Categories view beside Lists and Recent, with the auction house's categories. Click one to search it, such as Armor, Plate, Feet, or type in the box to search inside it.",
                title = "Super Auction House: Shopping Categories", module = "SuperAuctionHouse" },
        },
        changed = {
            { "Super Auction House: \"Share prices with these characters\" is removed. It didn't work.", module = "SuperAuctionHouse" },
        },
        fixed = {
            { "Super Auction House: \"Current prices\" on the Selling tab stops loading as soon as the game has sent every auction.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "3.10.1", date = "2026-11-11",
        fixed = {
            { "Super Auction House: with the window open, your Hearthstone and other items that can't be auctioned can be used from your bags.", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "3.10.0", date = "2026-11-11",
        new = {
            { "Players that the mobs and enemies near you are fighting are counted too, without their nameplate showing.",
                title = "Faction Tracker: Players in Nearby Fights", module = "FactionTracker" },
        },
        changed = {
            { "Faction Tracker: nothing is counted or shown while you're on a flight path.", module = "FactionTracker" },
            { "Instance Tracker: on WoW Forever, going back into an instance alive starts a new run, so a reset instance or another wing isn't added to the run before it. A corpse run back continues the run.", module = "InstanceTracker" },
            { "Auto Accept Summons: summons the game asks you to confirm with a warning are left to you.", module = "AutoSummon" },
            { "Sell Clutter Automatically: on WoW Forever, clutter is kept while a quest header in your quest log is collapsed, as on Classic Era.", module = "SellClutter" },
        },
        fixed = {
            "Settings window: the previews of Train All, Repair Automatically and Restock at Vendors no longer raise an error.",
            "Settings window: the search leaves out settings of a hidden section.",
            { "Super Auction House: the Selling list fills in by itself when the game is slow to load your bag items.", module = "SuperAuctionHouse" },
            { "Super Auction House: no more error after posting the last of an item.", module = "SuperAuctionHouse" },
            { "Super Auction House: \"Ask before posting at a low price\" also asks about auctions with only a starting bid.", module = "SuperAuctionHouse" },
            { "Super Auction House: a material several tracked recipes need is searched for with the full amount.", module = "SuperAuctionHouse" },
            { "Sell Clutter Automatically: a bound item the game hasn't loaded yet is kept.", module = "SellClutter" },
            { "Game Settings: a backup keeps your own value of a setting this tweak is holding.", module = "GameSettings" },
            { "Hide Quest Tracker: turning on \"In combat\" during a fight no longer leaves the tracker in the wrong state.", module = "QuestTracker" },
            { "Instance Tracker: a level-up no longer counts XP twice, and group members aren't left out of a run.", module = "InstanceTracker" },
            { "Instance Tracker: a level-up and large amounts of gold fit in their columns, and the instance filter resets when its instance has no runs left.", module = "InstanceTracker" },
        },
    },
    {
        version = "3.9.0", date = "2026-11-10",
        new = {
            { "Name a character from each of your game accounts in \"Share prices with these characters\", on both accounts. While both are online, the prices one of them saves are saved by the other too, a full scan included.",
                title = "Super Auction House: Shared Prices", module = "SuperAuctionHouse", path = { "general" }, setting = "shareWith" },
            { "Right-click the count on screen, out of combat, to start that zone's count over.",
                title = "Faction Tracker: Right-Click Reset", module = "FactionTracker", path = { "general" }, setting = "rightReset" },
            { "The count on screen hides in cities and inns. Turn off \"Hide in cities and inns\" to keep it.",
                title = "Faction Tracker: Hide in Cities and Inns", module = "FactionTracker", path = { "general" }, setting = "hideResting" },
        },
    },
    {
        version = "3.8.0", date = "2026-11-09",
        highlights = {
            { "Counts the Alliance and Horde players you come across in each zone. The count for the zone you're in shows on screen, and chat can say it when you enter. /hst factions lists every zone. It starts off: turn it on under Group & PvP.",
                title = "Faction Tracker", module = "FactionTracker" },
        },
        changed = {
            "Borders and dividers are a whole number of screen pixels thick at any UI scale: XP Tracker, Better Breath Meter, Druid Mana in Forms, Campfire Helper, Better World Refresh, Quest Item Button, Sell Clutter's bag marks, the Loot Window, Guild Message Popup, Bank Helper, Instance Tracker, Super Auction House and the settings window.",
            "Border size settings count screen pixels when EllesmereUI is loaded, as its own borders do.",
            { "Super Auction House: materials keep the copper in their prices. Only gear posts in whole silver.", module = "SuperAuctionHouse" },
            { "Super Auction House: a set undercut of half an item's price or more undercuts by 1 copper instead (1 silver for gear).", module = "SuperAuctionHouse" },
            { "Instance Tracker: deleting runs or clearing the history no longer lowers the hour's and day's counts.", module = "InstanceTracker" },
            { "Instance Tracker: its open window repaints once a second during a run, not on every kill, loot and coin.", module = "InstanceTracker" },
            { "Sell Junk Automatically: right after you log in, waits for your quests to load before selling grey items.", module = "SellJunk" },
            { "Bag Cleaner: no longer offers materials Sell Clutter never sells.", module = "BagCleaner" },
        },
        fixed = {
            "Settings window: the logo keeps the theme's color at large sizes.",
            "Settings window: a profile with a long run of spaces in its name, a file path or a word list no longer freezes the game.",
            "Settings window: an item list holding something that isn't an item no longer breaks its page.",
            { "Super Auction House: confirming \"Post at X?\" posts only the item, price and quantity it asked about.", module = "SuperAuctionHouse" },
            { "Super Auction House: a shopping list's result count leaves out the rows for what wasn't found.", module = "SuperAuctionHouse" },
            { "Super Auction House: another addon's search no longer replaces your shopping list of the same name.", module = "SuperAuctionHouse" },
            { "Super Auction House: deleting a realm's prices no longer leaves a copy of them behind.", module = "SuperAuctionHouse" },
            { "Instance Tracker: a reset instance is told apart once you target or mouse over a mob in it, and going back into the same one later isn't another entry.", module = "InstanceTracker" },
            { "Better Scrolling Combat Text: the death of a friendly target no longer shows a damage number.", module = "CombatText" },
            { "Better Tooltips: item and spell IDs show as soon as you choose a profile with them on.", module = "Tooltip" },
            { "Quest Marks & Rare Alerts: no more Lua error when the game hides a nameplate's state from addons.", module = "NameplateMarkers" },
            { "Chat Spam Filter: choosing a profile with no muted guilds no longer forgets the members of guilds your other profiles mute.", module = "ChatFilter" },
            { "Mail Expiry & Alt List: recognizes your characters typed as First-Surname on WoW Forever.", module = "MailHelper" },
        },
    },
    {
        version = "3.7.0", date = "2026-11-09",
        new = {
            { "Quest Reward Value: marks the reward that sells for the most in the quest log too.", module = "QuestRewards" },
        },
        changed = {
            "Better Breath Meter, Campfire Helper, Guild Message Popup and Quest Marks & Rare Alerts: \"Play a sound\" plays on the Master channel, so you hear it with sound effects off.",
            { "Better Scrolling Combat Text: hidden numbers in dungeons and raids are shortened like the rest (12.3k, 1.2m).", module = "CombatText" },
            { "Better Tooltips: the health text in dungeons and raids is shortened like the rest.", module = "Tooltip" },
            { "Sell Junk Automatically: keeps grey items a quest needs or an equipment set holds.", module = "SellJunk" },
            { "Sell Clutter Automatically: items on your Restock list are kept.", module = "SellClutter" },
            { "Sell Clutter Automatically: Always sell items in an equipment set, or that a RestedXP guide needs, are kept.", module = "SellClutter" },
            { "Bag Cleaner: keeps gear Sell Clutter keeps for its look.", module = "BagCleaner" },
            "Bag Cleaner and Bank Helper: items a RestedXP guide needs are kept only while \"Keep what its guides will need\" is on.",
            { "Super Auction House: asks before cancelling an auction you clicked.", module = "SuperAuctionHouse" },
            { "Super Auction House: alt-right-click buys show the price rise and ask for the typed quantity, as Shopping does.", module = "SuperAuctionHouse" },
            { "Super Auction House: History names your characters by their whole name on WoW Forever.", module = "SuperAuctionHouse" },
            { "Bag Tweaks: the combined bags description points to the game's options, where WoW Forever moved the setting.", module = "BagTweaks" },
        },
        fixed = {
            "Settings window: \"Money as letters (1g 1s 1c)\" now covers every amount: the Loot Window, tooltips, chat lines, previews and Super Auction House's price boxes.",
            { "Better Scrolling Combat Text: no more Lua error at login when the character's own profile is picked as it loads.", module = "CombatText" },
            { "Better Scrolling Combat Text: the sample hits use school colors only when \"Color spells by school\" is on.", module = "CombatText" },
            { "Sell Junk Automatically: keeps your Never sell items while Sell Clutter is off.", module = "SellJunk" },
            { "Sell Junk Automatically: \"Sell All Junk without asking\" leaves the game's confirmation up when the button would sell an item Sell Junk keeps.", module = "SellJunk" },
            { "Sell Clutter Automatically: the preview lists the items sold when \"List every item sold\" is on.", module = "SellClutter" },
            "Sell Clutter Automatically and Sell Junk Automatically: the previews say \"1 item\", not \"1 items\".",
            { "Bag Cleaner: waits for quest data before offering anything to delete.", module = "BagCleaner" },
            { "Bank Helper: waits for quest data before listing items.", module = "BankHelper" },
            { "Super Auction House: \"Auction listings\" off now leaves prices off the rows in its own window too.", module = "SuperAuctionHouse" },
            { "Super Auction House: no longer posts with a buyout equal to the starting bid.", module = "SuperAuctionHouse" },
            { "Super Auction House: its keys are let go while the game's auction window is up.", module = "SuperAuctionHouse" },
            { "Super Auction House: tooltip prices worked out before an item loaded are no longer kept.", module = "SuperAuctionHouse" },
            { "Super Auction House: \"Show favorites you have none of\" and \"Key for Cancel Next\" apply as soon as you change them.", module = "SuperAuctionHouse" },
            { "Appearance Collector: tooltips only mark the looks \"Which looks\" asks for.", module = "Appearances" },
            { "Campfire Helper: tooltip times match the countdown on screen.", module = "CampfireHelper" },
            { "Campfire Helper: uses a font or bar texture another addon registers after login.", module = "CampfireHelper" },
            { "Combo Points on Nameplates: empty points show while the game hides the count.", module = "NameplateComboPoints" },
            { "Quest Marks & Rare Alerts: the preview follows the quest marker settings.", module = "NameplateMarkers" },
            { "Aura Sounds: Play sample plays the sound you chose.", module = "AuraSounds" },
            { "Auto-Decline Shared Quests: the chat line names the whole character.", module = "BlockSharedQuests" },
            { "Instance Tracker: group members who share a first name are both recorded.", module = "InstanceTracker" },
            { "Loot Window: \"Vendor price\" and \"Most items at once\" apply to the lines already listed.", module = "LootWindow" },
            { "Quest XP in Quest Log: the reward on hover is written as the title writes it.", module = "QuestXP" },
            { "XP Tracker: the tweak list preview follows the bar's orientation, fill direction, spark and decimals.", module = "XPTracker" },
            { "Mail Expiry & Alt List: turned off at the mailbox, it no longer reads mail expiry away from it.", module = "MailHelper" },
        },
    },
    {
        version = "3.6.0", date = "2026-11-09",
        highlights = {
            { "Records each dungeon and raid run: how long it took, the XP, gold, kills, deaths, reputation and loot it gave, and who came along. Its window shows your runs, totals per instance, a run's details and how many instances you've entered against the hourly and daily limits. /hit opens it.",
                title = "Instance Tracker", module = "InstanceTracker" },
            { "At the bank, a list beside the bank window of what in your bags you could put away: crafting materials, gear and recipes you can't use, food and potions above your level, and items you already keep in the bank. Click one to bank it, or Bank all.",
                title = "Bank Helper", module = "BankHelper" },
        },
        new = {
            "Settings window: \"Money as letters (1g 1s 1c)\" shows every price as letters instead of coin icons.",
        },
        changed = {
            "Money in chat, tooltips and dialogs is written as 47g 21s 14c.",
        },
        fixed = {
            { "Super Auction House: prices draw with real coin icons again, lined up with the amounts.", module = "SuperAuctionHouse" },
            { "Super Auction House: posting no longer fails with \"Internal auction error\" on WoW Forever; prices post in whole silver.", module = "SuperAuctionHouse" },
            { "Super Auction House: Current prices stops loading for an item with no auctions.", module = "SuperAuctionHouse" },
            { "Bag Cleaner: prices under slots draw with real coin icons again.", module = "BagCleaner" },
        },
    },
    {
        version = "3.5.2", date = "2026-11-08",
        fixed = {
            { "Super Auction House: buying an item out works again.", module = "SuperAuctionHouse" },
            { "Super Auction House: the coin icons in prices line up with the amounts.", module = "SuperAuctionHouse" },
            { "Campfire Helper: no more error when hovering its icon in combat.", module = "CampfireHelper" },
        },
    },
    {
        version = "3.5.1", date = "2026-11-08",
        fixed = {
            { "Super Auction House: sales and purchases no longer show twice in History, and ones already doubled are merged.",
                module = "SuperAuctionHouse" },
        },
    },
    {
        version = "3.5.0", date = "2026-11-07",
        highlights = {
            { "Opens its own window at the auction house, with shopping lists, a selling screen that undercuts for you and a history of your sales and purchases. Scan the auction house to see prices on item tooltips anywhere.",
                title = "Super Auction House", module = "SuperAuctionHouse" },
        },
    },
    {
        version = "3.4.1", date = "2026-11-06",
        fixed = {
            { "Better Tooltips: a player's name no longer shows a server's internal name after it on WoW Forever.",
                module = "Tooltip" },
        },
    },
    {
        version = "3.4.0", date = "2026-11-06",
        changed = {
            { "Elite & Rare Markers is now Quest Marks & Rare Alerts. The game's nameplates mark elite and rare mobs themselves, so the dragons are gone: turn on the rarity icon in the game's nameplate settings if you don't see them.",
                module = "NameplateMarkers" },
        },
    },
    {
        version = "3.3.2", date = "2026-11-05",
        fixed = {
            "Settings window: the text on filled buttons such as \"Turn on\" could be missing.",
        },
    },
    {
        version = "3.3.1", date = "2026-11-05",
        fixed = {
            { "Better Tooltips: the guild line no longer shows a server's internal name after the guild on WoW Forever.",
                module = "Tooltip" },
        },
    },
    {
        version = "3.3.0", date = "2026-11-05",
        highlights = {
            { "Shows your free bag slots and your cheapest items by vendor price, wherever you place it in Edit Mode. Click an item to delete it, or right-click it to never see it here again.",
                title = "Bag Cleaner", module = "BagCleaner" },
        },
        fixed = {
            { "Right-Click Guild Invite: the game blocks addons from sending guild invites, so it now fills in your chat line and Enter sends the invite.",
                module = "GuildInvite" },
        },
    },
    {
        version = "3.2.0", date = "2026-11-03",
        new = {
            { "A spell you learn goes on an empty action button, now that the game no longer puts it there. Turn it off with \"Put new spells on your bars\".",
                title = "Upgrade Spell Ranks: New Spells on Your Bars", module = "SpellRanks", path = { "settings" }, setting = "placeNew" },
        },
        fixed = {
            { "Swing Timer Style: the out-of-range color waits for the swing to end, as the game's dimming now does.",
                module = "SwingTimer" },
            { "Better World Refresh: the chat line and alerts for a waiting refresh no longer repeat when the game announces it again.",
                module = "WorldRefresh" },
        },
    },
    {
        version = "3.1.0", date = "2026-10-20",
        new = {
            { "The sidebar lists the categories, and clicking one scrolls the tweak list to it. Each tweak has one switch.",
                title = "Settings: Category Sidebar" },
            { "Tweaks with several pages open on an Essentials tab with their main settings and a link to each other page.",
                title = "Settings: Essentials Tab" },
            { "A graph in the sidebar shows how much time Super Tweaks takes each frame. Turn it off with \"CPU graph\" in the cog's page.",
                title = "Settings: CPU Graph" },
        },
        changed = {
            "Settings: the path at the top of a tweak's page takes you back to its category or page.",
        },
        fixed = {
            { "Better Scrolling Combat Text: your old \"Damage over time\" choice now carries over to the game's \"Log Periodic Effects\" option.",
                module = "CombatText" },
            { "Better Scrolling Combat Text: the preview's mana gain says \"Mana\" again instead of 0.", module = "CombatText" },
            "Settings: Loot Window's font list says \"Game font\" and Better Scrolling Combat Text's says \"Combat text font\", whichever you open first.",
        },
    },
    {
        version = "3.0.1", date = "2026-10-16",
        changed = {
            { "Better Scrolling Combat Text: the \"Damage over time\" switch is gone, and your choice carries over to the game's own \"Log Periodic Effects\" option.",
                module = "CombatText" },
            { "Aura Sounds: \"A blessing fades\" names Salvation and Mass Salvation, as the game now calls them.",
                module = "AuraSounds" },
        },
        fixed = {
            { "Better World Refresh: \"Refresh now\" during combat says it can't, instead of leaving the bar stuck on \"Refreshing\".",
                module = "WorldRefresh" },
            { "Better World Refresh: the bar goes away when the game calls a world refresh off.", module = "WorldRefresh" },
            { "Better Scrolling Combat Text: turning off the game's \"Show Damage\" option now sticks.", module = "CombatText" },
        },
    },
    {
        version = "3.0.0", date = "2026-10-15",
        highlights = {
            { "Behind the new cog beside the close button, pick the settings window's look: Graphite, the new default, accented in your class color; Ember, the old look; or Moonwell. The logo and the Minimap Button match it.",
                title = "Settings: Themes" },
        },
        new = {
            { "The cog's page can turn off \"Animate previews\" and \"Play click sounds\", and picks the chat window tweaks' messages show in. The New Patch Dot switch, \"Reset window\" and the starting points are there too.",
                title = "Settings: Window Settings" },
            { "Middle-click the \"No camp buffs\" reminder to hide it until you reload.",
                title = "Campfire Helper: Hide the Reminder", module = "CampfireHelper" },
        },
        changed = {
            { "Better Tooltips: \"Show how many you have\" now starts off. Turn it on to get item counts back.",
                module = "Tooltip", path = { "extras" }, setting = "itemCounts" },
            { "Better World Refresh: \"Refresh by itself\" now starts at \"Never\".",
                module = "WorldRefresh", path = { "general" }, setting = "autoRefresh" },
            { "Campfire Helper: starts near the top of the screen instead of the middle. If you moved it, it stays where you put it.",
                module = "CampfireHelper" },
            "Settings: a setting's description shows when you point at it, and names, choices and descriptions are shorter.",
            "Settings: the previews of Quest Progress Sounds, Fast Loot, Bag Tweaks, Battleground Alerts, Guild Message Popup, Better World Refresh, Swing Timer Style and Aura Sounds show just the preview.",
            "Patch notes: shorter lines, titled new features, and highlights no longer repeated in the lists.",
        },
        fixed = {
            { "Better Scrolling Combat Text: the combo points notice no longer errors on PvP targets.", module = "CombatText" },
            { "Better Scrolling Combat Text: spell alerts still hide once used after you change a setting.", module = "CombatText" },
            { "Chat Spam Filter: turning it off during Find members no longer sends your /who answers to the Who window.",
                module = "ChatFilter" },
            { "Consumable Macros: turned off and back on, Feed Pet asks again what your pet eats.", module = "ConsumableMacros" },
            { "Quest Item Button: turned off and back on, it shows the right item and your current key.", module = "QuestItemButton" },
            { "Loot Window: the border is sharp at any scale from the first window.", module = "LootWindow" },
            { "Better Breath Meter: the settings preview no longer turns black or loses its \"Breath\" label.", module = "BreathMeter" },
            "Settings search shows each setting's description as it is now.",
            "Patch notes: the Quest Mobs and Guild Message Popup font entries open their settings.",
        },
    },
    {
        version = "2.1.0", date = "2026-10-14",
        highlights = {
            { "The game's swing timer in your own colors and texture, with a color of its own while your target is out of range. Bars can hide while they aren't swinging, so the melee and ranged bars share a spot. Starts off.",
                title = "Swing Timer Style", module = "SwingTimer" },
            { "On WoW Forever, a quest mark beside the mobs your quests need.",
                title = "Elite & Rare Markers: Quest Mobs", module = "NameplateMarkers", path = { "markers" }, setting = "quest" },
            { "Item tooltips say how many you have in your bags, bank and, on WoW Forever, account bank.",
                title = "Better Tooltips: Item Counts", module = "Tooltip", path = { "extras" } },
        },
        new = {
            { "The health bar can go from green to red as health drops, also in combat and dungeons.",
                title = "Better Tooltips: Health Colors", module = "Tooltip", path = { "health" }, setting = "colorBy" },
            { "Mute whole guilds by name. Their members are recognized as you see them, in your group and with /who.",
                title = "Chat Spam Filter: Muted Guilds", module = "ChatFilter", path = { "general" }, setting = "mutedGuilds" },
        },
        changed = {
            { "Better Tooltips: the Alliance or Horde line is now a see-through faction logo in the tooltip's corner. Under Faction, choose a line in the faction's color or the game's own.",
                module = "Tooltip", path = { "faction" }, setting = "factionStyle" },
            { "Better Tooltips: the health bar updates when health changes instead of ten times a second.",
                module = "Tooltip", path = { "health" } },
            { "Better Tooltips: the settings preview follows every setting.", module = "Tooltip" },
        },
        fixed = {
            { "Better Scrolling Combat Text: big numbers on nameplates keep their outlines whole on 4K screens.",
                module = "CombatText" },
        },
    },
    {
        version = "2.0.1", date = "2026-10-13",
        fixed = {
            { "Better Tooltips: no more \"blocked from an action only available to the Blizzard UI\" message at login on WoW Forever. Recent Allies lines show once you've opened the Social window's Recent Allies list.",
                module = "Tooltip", path = { "extras" } },
        },
    },
    {
        version = "2.0.0", date = "2026-10-13",
        highlights = {
            { "On WoW Forever, a campfire on screen shows when you're near a fire, counts down the minute you sit, and keeps your camp buffs' time left up, blinking as they run out.",
                title = "Campfire Helper", module = "CampfireHelper" },
            { "On WoW Forever, a countdown bar to the world refresh, with alerts, click to refresh and a key binding. It can refresh for you at a safe moment. Starts off.",
                title = "Better World Refresh", module = "WorldRefresh" },
            { "On WoW Forever, a mark on gear whose look you haven't collected, in your bags, at vendors, in the Loot Window and in tooltips. Sell Clutter Automatically keeps that gear.",
                title = "Appearance Collector", module = "Appearances" },
            { "Export your profile as text to share it, and import one from someone else.",
                title = "Profiles: Share Your Profile" },
        },
        new = {
            { "How long you have left to enter a battleground, a taskbar flash as the invite runs out and as the gates open, and the result in chat.",
                title = "Battleground Alerts", module = "BattlegroundAlerts" },
            { "One button and a key for the usable item of the quest you're on. Starts off.",
                title = "Quest Item Button", module = "QuestItemButton" },
            { "A sound when you finish a quest objective, and another when the quest is ready to turn in. Starts off.",
                title = "Quest Progress Sounds", module = "QuestSounds" },
            { "A sound when buffs or debuffs you choose appear, stack or fade, with presets for every class. Works in combat and dungeons. Starts off.",
                title = "Aura Sounds", module = "AuraSounds" },
            { "Your mana under the player frame in cat and bear form.", title = "Druid Mana in Forms", module = "DruidMana" },
            { "Your combo points on your target's nameplate, for rogues and for druids in Cat Form.",
                title = "Combo Points on Nameplates", module = "NameplateComboPoints" },
            { "On WoW Forever, says in chat how many Legacy points each challenge gives and how many you have to spend. /hst legacy opens the Legacy window.",
                title = "Legacy Tracker", module = "LegacyTracker" },
            { "On WoW Forever, players in your Recent Allies show where and when you last played together, and your note on them.",
                title = "Better Tooltips: Recent Allies", module = "Tooltip", path = { "extras" } },
            { "Switches for settings WoW Forever's options don't show: threat percentage, target frame debuffs, item comparison, outlines, the navigation marker, map fade, automatic quest tracking and the Praise the Sun banner.",
                title = "Game Settings: More Switches", module = "GameSettings" },
            { "A Feed Pet macro for hunters, and Main Hand and Off Hand macros with your best stone, oil or poison.",
                title = "Consumable Macros: Pet and Weapon Macros", module = "ConsumableMacros" },
            { "Buys the vendor reagents for the recipes you track, for as many crafts as you choose.",
                title = "Restock at Vendors: Tracked Recipes", module = "Restock", path = { "general" }, setting = "recipes" },
            { "Critical hits can shake, and scroll areas have Horizontal and Vertical sliders. With the game's own numbers, choose whether they fly out to the sides and which hits show.",
                title = "Better Scrolling Combat Text: Crit Shake", module = "CombatText" },
            { title = "Guild Message Popup: Font", module = "GuildMOTD", path = { "popup" }, setting = "font" },
            { title = "Better Breath Meter: Text Color", module = "BreathMeter", path = { "look" }, setting = "textColor" },
            { "Drag the edge of the settings window's sidebar to resize it.", title = "Settings: Resizable Sidebar" },
        },
        changed = {
            { "Better Scrolling Combat Text: damage to enemies uses the game's own numbers by default. Numbers on nameplates are still under Enemies > Show.",
                module = "CombatText", path = { "enemies" }, setting = "enemyMode" },
            { "Better Scrolling Combat Text: the Spell icons setting is gone; spell alerts and aura notices show as text.",
                module = "CombatText" },
            "Settings: options that don't apply to your choices are hidden, and long lists such as Chat Spam Filter's words get taller boxes that wrap and scroll.",
            "Settings: the previews of Better Scrolling Combat Text, Fast Loot, Loot Window, XP Tracker, Better Breath Meter, Guild Message Popup and Mail Gold Guard follow every setting.",
            "Settings: shorter, clearer setting descriptions, chat messages and tooltips.",
        },
        fixed = {
            { "Better Scrolling Combat Text: damage numbers keep their last digit.", module = "CombatText" },
            { "Mail Gold Guard: returns the mail you clicked even when another looks just like it.", module = "MailGuard" },
            { "Better Breath Meter: turning it off mid-dive brings back the game's breath bar.", module = "BreathMeter" },
            "Profiles: on WoW Forever, switching profiles on one character no longer changes the profile other characters with the same first name start with.",
            "Settings search: the arrow keys scroll to the highlighted result.",
        },
    },
    {
        version = "1.2.1", date = "2026-10-12",
        changed = {
            { "XP Tracker: the EUI / Inter preset is gone. Your current look stays.",
                module = "XPTracker", path = { "general" } },
        },
        fixed = {
            "On WoW Forever, characters with the same first name no longer share XP Tracker times, Guild Message Popup's last message, Game Settings' saved settings and Mail Expiry & Alt List's records.",
            "On WoW Forever, surnames are recognized: Auto-Decline's \"Let through\" friends, Mail Gold Guard's own characters, guild notes on tooltips and Right-Click Guild Invite all match \"First Surname\", and the tooltip's target line shows it.",
            { "Mail Expiry & Alt List: alts are listed by the full name the To: field takes. On WoW Forever, each alt reappears once you log in on it.",
                module = "MailHelper" },
            { "Auto-Decline Battle.net Friend Requests: no longer turns down in-game friend requests on WoW Forever.",
                module = "BlockFriendRequests" },
            { "Better Scrolling Combat Text: combo point notices keep up when you switch targets.",
                module = "CombatText", path = { "notices" }, setting = "comboPoints" },
            { "Hide Issue Reporter: unavailable outside the beta and test clients.",
                module = "HideIssueReporter" },
        },
    },
    {
        version = "1.2.0", date = "2026-10-12",
        highlights = {
            { "Pages with sub-pages, such as Better Scrolling Combat Text's Notices, start their row of buttons with Overview, which takes you back to the page's own settings.",
                title = "Settings: Overview Button", module = "CombatText", path = { "notices" } },
        },
        changed = {
            { "Hide Issue Reporter: now starts off. If you never changed it, the Issue Reporter button shows again; turn the tweak on to hide it.",
                module = "HideIssueReporter" },
        },
        fixed = {
            { "Fast Loot: without EllesmereUI, the Outline setting shows Outline instead of an empty choice.",
                module = "FastLoot", path = { "items" }, setting = "outline" },
            { "Consumable Macros: the preview's labels fit under their buttons.", module = "ConsumableMacros" },
        },
    },
    {
        version = "1.1.0", date = "2026-10-11",
        highlights = {
            { "The tweak list opens with a welcome card: keep the defaults, add the leveling set (Auto Accept & Turn In Quests, Skip NPC Chat, Sell Junk Automatically, Repair Automatically, Fast Loot, Upgrade Spell Ranks and Auto-Equip Bags), or start with every tweak off.",
                title = "Welcome Card" },
        },
        new = {
            { "The first time you log in, a chat line says how many tweaks are on and how to choose yours.",
                title = "First Login Message" },
        },
        changed = {
            { "Auto-Decline Guild Charters: now starts off, like the other Auto-Decline tweaks.", module = "DeclineCharters" },
            { "Elite & Rare Markers: the rare alert is silent unless you turn on \"With a sound\".",
                module = "NameplateMarkers", path = { "general" }, setting = "sound" },
            { "Guild Message Popup: \"At login, only if changed\" now starts on, so the same message doesn't pop up at every login and /reload.",
                module = "GuildMOTD", path = { "general" }, setting = "onlyChanged" },
            { "XP Tracker: \"Click-through\" now starts on, so clicks and camera drags reach the world behind the locked bar. Turn it off for the tooltip and right-click settings.",
                module = "XPTracker", path = { "general" }, setting = "clickThrough" },
            { "Quest XP in Quest Log: says it needs Questie on WoW Forever, which doesn't tell addons how much XP a quest gives.", module = "QuestXP" },
            { "Minimap Button: starts in a new spot, clear of other addons' minimap buttons.", module = "MinimapButton" },
        },
        fixed = {
            { "XP Tracker: no longer prints your /played time in chat at every login.", module = "XPTracker" },
            "Text in a font you don't have installed uses your game language's font, so Russian, Korean and Chinese text no longer shows blank.",
            { "Elite & Rare Markers: no second marker beside the game's own on Classic Era nameplates.", module = "NameplateMarkers" },
        },
    },
    {
        version = "1.0.0", date = "2026-10-11",
        summary = "First release. Opinionated and highly optimized quality-of-life tweaks for WoW Forever in one neat package.",
        new = {
            { "XP Tracker, Kills to Level, Quest XP in Quest Log, Screenshot Level-Ups, Upgrade Spell Ranks and Train All.", title = "Leveling" },
            { "Auto Accept & Turn In Quests, Skip NPC Chat, Quest Item Sparkle, Quest Reward Value and Hide Quest Tracker.", title = "Quests & NPCs" },
            { "Loot Window, Movable Loot Rolls, Fast Loot, Sell Junk Automatically, Sell Clutter Automatically, Repair Automatically and Restock at Vendors.", title = "Loot & Vendors" },
            { "Consumable Macros, Mail Expiry & Alt List, Mail Gold Guard, Auto-Equip Bags and Bag Tweaks.", title = "Items & Mail" },
            { "Auto Accept Summons, Auto Accept Resurrection, Auto Release in Battlegrounds and Group Finder Whispers.", title = "Group & PvP" },
            { "Right-Click Guild Invite, Guild Message Popup and Chat Spam Filter.", title = "Social" },
            { "Battle.net friend requests, duels, guild charters, join requests, party invites and shared quests, letting friends, guild or community members through if you choose.", title = "Auto-Decline" },
            { "Better Tooltips, Better Scrolling Combat Text, Better Breath Meter, Elite & Rare Markers, Error Message Filter, Minimap Button, Game Settings and Hide Issue Reporter.", title = "Interface" },
            { "Mute Mount Sounds and Mute Custom Sounds.", title = "Sound" },
            { "Search, previews of what each tweak does, and profiles. Type /hst to open it.", title = "Settings Window" },
            { "Click the version beside the settings window's title. A blinking dot there means there's something new; New Patch Dot, at the top of the notes, turns it off.", title = "Patch Notes" },
        },
    },
}

-- The kinds of change, in the order a release lists them.
HST.patchNoteKinds = {
    { key = "new", name = "New Features" }, { key = "changed", name = "Changes" }, { key = "fixed", name = "Bug Fixes" },
}

-- New Patch Dot: whether the version beside the settings window's title blinks a dot while there are unseen notes
-- (on unless turned off; account-wide).
function HST:NotesDotOn() return self.db.global.notesDot ~= false end

function HST:SetNotesDot(on)
    if on then self.db.global.notesDot = nil else self.db.global.notesDot = false end
end

-- Major.minor series ("7.0.1" -> "7.0"): patch releases fold into their minor release in game and don't re-blink the
-- New Patch Dot, while HST.patchNotes keeps each X.Y.Z entry for CHANGELOG.md and per-tag release notes.
local function MinorSeries(version)
    return version and version:match("^(%d+%.%d+)") or version
end

local function AppendNotes(dst, src)
    if not src or #src == 0 then return dst end
    dst = dst or {}
    for i = 1, #src do dst[#dst + 1] = src[i] end
    return dst
end

-- A series' entries as one release, in the newest one's version and date.
local function MergeSeries(notes, first, last)
    if first == last then return notes[first] end
    local head = notes[first]
    local merged = { version = head.version, date = head.date }
    for i = first, last do
        local entry = notes[i]
        if not merged.summary and entry.summary then merged.summary = entry.summary end
        merged.highlights = AppendNotes(merged.highlights, entry.highlights)
        for _, kind in ipairs(HST.patchNoteKinds) do
            merged[kind.key] = AppendNotes(merged[kind.key], entry[kind.key])
        end
    end
    return merged
end

-- Whether this account has yet to open the newest major/minor release's notes (saved account-wide, by X.Y series).
function HST:HasUnseenNotes()
    local latest = self.patchNotes[1]
    if not latest then return false end
    local seen = self.db.global.notesSeen
    return not seen or MinorSeries(seen) ~= MinorSeries(latest.version)
end

function HST:MarkNotesSeen()
    local latest = self.patchNotes[1]
    if latest then self.db.global.notesSeen = MinorSeries(latest.version) end
end

-- The releases the patch notes page shows, newest first: one per X.Y minor series, patch releases folded in. Made the
-- first time something asks for them.
function HST:PatchNoteReleases()
    if self.patchNoteReleases then return self.patchNoteReleases end
    local releases, notes, n = {}, self.patchNotes, #self.patchNotes
    local i = 1
    while i <= n do
        local series, last = MinorSeries(notes[i].version), i
        while last < n and MinorSeries(notes[last + 1].version) == series do last = last + 1 end
        releases[#releases + 1] = MergeSeries(notes, i, last)
        i = last + 1
    end
    self.patchNoteReleases = releases
    return releases
end

-- How many of those releases, from the newest, came out since this account last opened the notes (only the newest, for
-- one that never has).
function HST:UnseenReleases()
    if not self:HasUnseenNotes() then return 0 end
    local seen = MinorSeries(self.db.global.notesSeen)
    for i, release in ipairs(self:PatchNoteReleases()) do
        if MinorSeries(release.version) == seen then return i - 1 end
    end
    return 1
end

-- The patch notes page: one block (Settings/Panel.lua's Build.notes) showing a release at a time, with a rail of them
-- beside it; the panel puts the New Patch Dot switch in the page's header.
function HST:PatchNotesOptions()
    if self.patchNotesOptions then return self.patchNotesOptions end
    self.patchNotesOptions = { type = "group", name = "Patch Notes", args = { notes = { type = "notes", order = 1 } } }
    return self.patchNotesOptions
end
