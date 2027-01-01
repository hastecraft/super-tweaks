# Changelog

Generated from `HastesSuperTweaks/PatchNotes.lua` by `tools/changelog.py`; don't edit it by hand. The same notes show in game: click the version beside the settings window's title.

## 7.2.5 (2026-12-31)

This update also includes the 7.2.4 fixes for Upgrade Spell Ranks and Better Ready Check.

### Changes

- Super Auction House: the Buy tab and command palette wait for a short pause in typing before looking up item suggestions.
- Super Auction House: leaving Below vendor or Disenchant stops loading items for that view.

### Bug Fixes

- Auto-Sell: Keep Grey Gear now protects grey weapons and armor from Sell Leveling Clutter too.
- Gear Upgrades: the quest reward arrow picks the bigger upgrade when several choices fill empty slots or replace gear with no useful stats.
- Consumable Macros: Feed Pet waits while quests are loading or hidden under collapsed headers so it won't use quest food.
- Aura Alerts: a buff from another player no longer shows as missing just because combat hides it.
- Super Auction House: shopping lists count purchases from every tab while the items are still in your mail.
- Super Auction House: Scan on open runs the first time you open Upgrades on each visit.
- Super Auction House: changing your selection while a purchase goes through no longer lets you spend past your Upgrades budget.
- Super Auction House: closing the bank or mailbox right after taking an item no longer counts it twice on an alt.
- Super Auction House: when the cheapest version of an item goes up in price, the item still shows the lowest price across all versions.

## 7.2.4 (2026-12-27)

### Bug Fixes

- Upgrade Spell Ranks: in a stance or form, new spells go on the bar you see, not the one hidden behind it.
- Better Ready Check: shows first and last names on WoW Forever.

## 7.2.3 (2026-12-23)

### Bug Fixes

- Super Auction House: the ledger tells sales that look the same apart, so none is missed or counted twice.
- Super Auction House: Post Scan prices correctly when your rules pass over every auction, and right after you log in.
- Super Auction House: the undercut check keeps your auction when the others are under your Never post below price.
- Super Auction House: the close button works in combat, and the Desk no longer gets stuck reading prices.
- Super Auction House: less stutter in the Desk, the Buy and Craft tabs and at the end of a full scan.
- Group Finder: a smoother first search, and it follows profile changes.
- Gear Shift: an item the game refuses to equip no longer stays on your cursor.
- Gear Upgrades: a ring or trinket you already wear no longer shows as an upgrade for the other slot.
- Alt Dashboard: mail counts stay right, also past 50 letters.
- Instance Tracker: on WoW Forever, the hourly count covers all your characters on the same ruleset.
- Dungeon Timer: after a reset, clicking a boss targets the right one, and it follows the global bar texture.
- Farm Tracker: its menu opens without a stall, and your session is kept when the game is slow to load your name.
- Death Recap: deaths are kept when the game is slow to load your name, and a test no longer stays under a real one.
- Campfire Helper: the fire and glow move again after being hidden.
- Bags: a new bag is equipped once it has loaded, and the sort button stays after Alt+Z.
- Better Ready Check: names no longer stay gray when their class loads late.
- Battleground Alerts: no more error on a countdown the game hides.
- Windows closed while you drag them can be moved again, and shared profiles keep your column widths.

## 7.2.2 (2026-12-23)

### Bug Fixes

- Super Auction House: the cleanup in 7.2.0 could remove a real sale from your history. It can't any more, and with TradeSkillMaster those sales come back.
- Super Auction House: a price warning you never answered could post its item later, with the next warning you accepted.
- Super Auction House: one auction of your alt's no longer hides everyone else at the same price when you buy, post or check for undercuts.
- Super Auction House: groups sold to vendors only sell the exact item, never a soulbound or better version of it.
- Super Auction House: importing settings brings the Desk's layout along.
- Better Ready Check: weapon buffs that ran out go away, and letting go of the mouse off a name no longer sends the whisper.
- Better Tooltips: guild notes no longer show twice in small guilds.
- Gear Upgrades: the defense cap works, and marks in your bags always match what's in them.
- UI & Bar Snapshots: all 30 character macros are restored, not just 18.

## 7.2.1 (2026-12-23)

### Bug Fixes

- Group Finder: it remembers what you pick for each character, instead of showing one character's dungeon and role on another. Your saved picks start fresh once.

## 7.2.0 (2026-12-23)

### New Features

- Super Auction House: Edit Your Desk. Move, resize or hide anything on the Desk. Click Edit Desk at the bottom of the window; Reset layout puts it all back.
- Super Auction House: Compare Any Days. Pick on the Desk whether prices compare with the last 1, 3, 7 or 14 days. It starts at 1, and a new column always compares with the last 7.
- Better Ready Check: Flask and Elixirs. Flask and elixirs have a column each, with an icon for every elixir, so you can see who has a flask but no elixirs.
- Better Ready Check: Whisper What's Missing. Click a member to whisper them what they're missing: food, flask, elixirs or repairs.
- Better Ready Check: Weapon Buffs. A column shows oils, stones, poisons and imbues, for group members who have Better Ready Check on too.

### Changes

- Super Auction House: Quick now posts for 8 hours, and Fair and Protected for 24.
- Super Auction House: the Sell tab's bag list can be dragged out to half the window.
- Better Ready Check: leveling elixirs no longer count from level 55, and members who never answered keep the question mark.
- Patch notes: scroll down to read every release, so you see what you missed if you skipped one.
- Settings: the list of tweaks shows names only, and the CPU graph is off unless you turn it on.
- Simpler wording everywhere. Deal Radar is now Sniper, and Batch Post Scan is now Post Scan.

### Bug Fixes

- Super Auction House: with TradeSkillMaster, some sales counted twice and made your profit too high. The extra copies are removed.
- Super Auction House: the presets show how long auctions really last (2, 8 or 24 hours) and what the deposit costs.
- Super Auction House: columns fit right away when you switch the bag list between Icons and List.
- Better Tooltips: pointing at a guildmate no longer reads your whole guild roster at once, which could stutter in a big guild.
- Better Ready Check: one buff the game hides no longer hides all of a member's buffs.
- Better Ready Check: rum no longer counts as food. Juju Guile, Might of Stormwind and three foods now count.

## 7.1.0 (2026-12-22)

### New Features

- Death Recap: Resurrection Alert. When someone offers you a resurrection, the death panel and its bigger Accept button glow gold, a sound plays and your taskbar flashes, and again with 10 seconds left. Try it with /hst death res.

## 7.0.6 (2026-12-22)

### Bug Fixes

- Setup wizard: no set of tweaks turns on Death Recap any more. It stays off until you turn it on.

## 7.0.5 (2026-12-22)

### Bug Fixes

- Flight Timer: the countdown on routes you haven't flown yet is accurate, usually to the second. It ran out a few seconds early.

## 7.0.4 (2026-12-22)

### Bug Fixes

- Flight Timer: direct flights no longer show a "no stops" box.

## 7.0.3 (2026-12-22)

### Bug Fixes

- Super Auction House: Batch Post Scan no longer skips gear and recipes the game is still loading, and shows damaged gear that needs repair.
- Super Auction House: the Quick preset passes over auctions cheap enough to buy and resell instead of matching them, which could list an item for 1c.

## 7.0.2 (2026-12-22)

### Changes

- Loot: the loot window is a plain dark box by default. The burnt page is still there under Window > Style.

### Bug Fixes

- Flight Timer: the timer always goes away when you land, even with the game in the background.
- Flight Timer: a direct flight says it has no stops, instead of leaving out the get off button.
- Super Auction House: prices are no longer cut off with "..." when money shows as coin icons.

## 7.0.1 (2026-12-21)

### Bug Fixes

- Super Auction House: the Desk's profit chart shows a minus sign for losses.

## 7.0.0 (2026-12-21)

### Super Auction House, Rebuilt

Opens on the Desk: your gold, auctions, mail and 30-day profit, with deals and price moves across the market. Post Scan prices your whole bag by your rules and posts it one key press at a time.

### Flight Timer

Shows your flight with every stop on the way and a countdown to landing, even on a route you've never flown. One click gets you off at the next stop. It starts off.

### Death Recap

Shows what killed you, the hits and heals before it and the defensives you had ready. Its panel can replace the game's death dialog. It starts off.

### Alt Dashboard

Every character's gold, rested XP, profession cooldowns, expiring mail and raid lockouts in one window. Open it with /hst alts. It starts off.

### New Features

- UI & Bar Snapshots. Saves your action bars, keybinds and character macros by name, to load on another spec or character or share as text. Backs up your Edit Mode layouts too. It starts off.
- Better Cursor. Keeps a pointer on screen while you turn the camera. Can outline the cursor itself, add a glow or ring around it, and show rings that fill with your global cooldown and casts. It starts off.
- Game Menu. Drag the Escape menu anywhere and scale it. It opens where you left it. It starts off.
- Super Auction House: Cancel Scan. Checks your auctions against the live listings and your rules, and finds the ones worth cancelling to post again. Each press cancels one.
- Super Auction House: Command Palette. Press Ctrl+K and type to open a tab, start a scan, find a shopping list or look up any item with a saved price.
- Super Auction House: Upgrades Tab. Finds gear upgrades within a budget, scored with Gear Upgrades' stat weights, and buys them one click at a time. Off until you turn on "Upgrades tab".
- Super Auction House: TSM Prices. With TradeSkillMaster installed, prices come from it first, and its sales and purchases are added to your Ledger. Turn off "TSM mode" to put your own prices first.
- Resizable Columns. Drag the line between two column headers to size a column in Super Auction House, Group Finder and Instance Tracker. Double-click it to reset.
- Setup Wizard. Pick a theme and a set of tweaks to start with. Open it any time with /hst welcome.
- Share a Tweak. Every tweak's page has Export and Import, so you can share one tweak and leave the rest alone. Profile strings can carry which tweaks are on.
- Edit Mode Nudging. Click one of this addon's frames in Edit Mode, then move it with the arrow keys, or 10 at a time with Shift.
- Quick Windows. Right-click the minimap button for a menu of the windows you have on.

### Changes

- Many small tweaks are now part of bigger ones. They keep their settings, and what you had off stays off.
- Aura Alerts: the new name for Aura Reminders, now with Aura Sounds and Windfury Sound.
- Instance Tracker: now includes Dungeon Timer.
- Battlegrounds: the new name for Battleground Alerts, now with Better Battleground Countdown and Auto Release in Battlegrounds.
- Loot: the new name for Loot Window, now with Fast Loot and Movable Loot Rolls.
- Auto-Sell: the new name for Sell Clutter Automatically, now with Sell Junk Automatically.
- Quest & NPC Automation: the new name for Auto Accept & Turn In Quests, now with Skip NPC Chat.
- Auto-Accept: Auto Accept Summons and Auto Accept Resurrection in one tweak.
- Auto-Decline: the six Auto-Decline tweaks in one.
- Mail: the new name for Mail Expiry & Alt List, now with Mail Gold Guard.
- Chat Filters: the new name for Chat Spam Filter, now with Hide Warlock Pet Chatter.
- Bags: the new name for Bag Tweaks, now with Auto-Equip Bags.
- Game Settings: now includes Hide Ghost Effect and Quest Item Sparkle. Edit Mode backups moved to UI & Bar Snapshots, and console settings are no longer backed up.
- Mute Custom Sounds: now includes Mute Mount Sounds.
- XP Tracker: now includes Kills to Level, which works with the bar off.
- The minimap button is no longer a tweak: show or hide it from the settings window's cog.
- Removed Auto-Invite Customers, Faction Tracker, Hide Issue Reporter, Quest XP in Quest Log and Zone Levels on World Map.
- Tweaks are in eight categories instead of ten, setting rows are more compact, and the patch notes have a new page.
- Super Auction House: the tabs are now Desk, Buy, Sell, Auctions, Craft and Ledger.
- Super Auction House: the Sell tab opens on Batch Post Scan. Choose Single Item under "Sell tab opens on".
- Super Auction House: Skip is now Tab instead of Shift+Space, and buttons show the key that presses them.
- Super Auction House: prices always show every coin, such as 19g 00s 00c.
- Super Auction House: the leveling paths for Tailoring, Blacksmithing, Engineering and First Aid follow the latest guides.
- Enemy Alerter: new alert sounds. It no longer alerts when an enemy goes into stealth.
- Screenshot Level-Ups: starts off for new players. If you had it on, it stays on.

### Bug Fixes

- Group Finder: Enter in the Who box sends the search, and you can search during combat.
- Super Auction House: saved prices and sales are no longer split up when WoW Forever moves you to another shard.
- Super Auction House: a sold stack of materials could count for more than it sold for.
- Super Auction House: with "Open on" set to the game's window, its button could open an empty window.
- Super Auction House: the game's auction house could show faintly behind the window.
- Super Auction House: its button on the game's window is now a tab that doesn't cover other addons' tabs.
- Mail: alts could be missing from the alt list on WoW Forever.
- Resizing the settings window is much smoother.

## 6.6.2 (2026-12-15)

### Bug Fixes

- Enemy Alerter: "Off in cities and inns" now also pauses in neutral towns and sanctuaries (Gadgetzan, Booty Bay, Ratchet, Everlook, Cenarion Hold, Light's Hope Chapel and the rest).

## 6.6.1 (2026-12-15)

### Changes

- Patch Notes: patch releases now fold into their minor release in game so hotfixes don't hide a bigger update's notes, and the New Patch Dot only blinks for major and minor updates.
- Less work in the background for Sell Clutter Automatically, Bag Cleaner, Better Tooltips and Super Auction House.

### Bug Fixes

- Loot Window: items and money picked up while auto-looting or looting quickly no longer go missing from the loot list.
- Bag Cleaner: bags stay in sync when items move or bags fill up.
- Dungeon Timer: cached boss and wing text updates reliably during a run.
- Super Auction House: fixed stale item tooltips, watchlist updates and mail tracking edge cases.
- Hiding the UI (Alt+Z) or entering a cinematic no longer closes or resets open addon windows.

## 6.6.0 (2026-12-14)

### Enemy Alerter

Lists the enemy players near you and alerts you when one shows up, goes into stealth or is on your Kill on sight list. Click a row to target the player, or right-click it to put them on Kill on sight, ignore them or add a note. It starts off.

### New Features

- Farm Tracker: Hide the Panel. /hft shows or hides the panel, and there's a "Hide the panel" setting. The session keeps counting while it's hidden.

### Changes

- Better Ready Check: warriors and rogues no longer show Blessing of Wisdom as missing, and priests, mages and warlocks no longer show Blessing of Might.
- Super Auction House: what you bought with Buy Next is remembered until you take it from your mail, so a list doesn't offer it again.
- Shorter descriptions for 24 tweaks.
- Less work in the background for Sell Clutter, Bag Cleaner, Loot Window, XP Tracker, Better Ready Check and Super Auction House.

### Bug Fixes

- Better Ready Check: a check could stay open when the game didn't say how long it runs, and a row could show the buffs of the member who had it before.
- Super Auction House: "Ignore auctions with less time left than" now works for materials.
- Super Auction House: "Could post at" is rounded the way it posts and respects the rule's maximum.
- Super Auction House: the Sniper stopped when you picked another source between passes.
- Super Auction House: the craft key stayed bound after closing professions in combat, and the queue's target boxes overwrote what you typed.
- Super Auction House: a post could be reported as refused after an unrelated auction house error.
- Campfire Helper: timers follow a camp buff that refreshes in place.
- Group Finder: My Listing stayed on "posting" after a listing failed.
- XP Tracker: completed quest XP shows as unknown on WoW Forever without Questie, not 0.
- Rep Tracker: the session readout showed the last session's gain right after turning the tweak on.

## 6.5.0 (2026-12-13)

### Changes

- Better Ready Check: click the window's title to minimize it.

## 6.4.0 (2026-12-12)

### Changes

- Farm Tracker: loot counts at its auction price when that's higher than its vendor price, and Common and better loot now does so by default.
- Farm Tracker: auction prices can also come from TradeSkillMaster.

## 6.3.0 (2026-12-09)

### Better Ready Check

When a ready check starts, shows each member's answer, food, flask and raid buffs, with how many are missing each. Click a column to say who's missing it in chat. It starts off.

## 6.2.0 (2026-12-09)

### Farm Tracker

Shows your farming session on screen: mobs killed, items looted, quest and looted gold, what the loot is worth and gold an hour. Right-click it for your stats by day and zone. It starts off.

### Bug Fixes

- Group Finder: a /who result no longer causes a blocked action error.
- Dungeon Timer: text with no outline has a drop shadow.

## 6.1.0 (2026-12-07)

### New Features

- Group Finder: Icon Filters. Filter by class, by the role a group needs or a player plays, and by playstyle, with icon buttons. Click a section's header to fold it away.
- Group Finder: Groups I Can Join. Shows only groups that aren't full, have room for a role your class can take, and run something for your level.

### Changes

- Group Finder: activities show their dungeon or raid icon. Click the icon to pick the activity.
- Group Finder: group rows show where the group is, and "Clear filters" turns every filter off.
- Group Finder: Whisper and Invite are icons on the row you point at.
- Group Finder: searches again when you open it after your group changed.
- Close and clear buttons are an X in a circle, and title bar close buttons are as big as the cog beside them.

### Bug Fixes

- Group Finder: you can write a note when you list your group.
- Group Finder: activities you picked stay picked when your listing updates.
- Consumable Macros: Feed Pet no longer feeds your pet food a quest in your log asks for.

## 6.0.0 (2026-12-06)

### New Features

- Dungeon Timer: Wings. In Scarlet Monastery, Blackrock Spire, Stratholme and Dire Maul, the timer shows the wing you're in, with its name and bosses, and keeps a best time for each wing.
- Dungeon Timer: Progress Bar. A bar under the clock fills as the bosses die. Choose its texture and border.
- Instance Tracker: Free Place Alerts. Says in chat when a place under the hourly limit frees, after the game says you've entered too many instances.
- Instance Tracker: Tell the Group About Resets. As the group's leader, resetting instances tells your group.
- Mute Custom Sounds: Anvils. Mutes hammering on anvils, the smiths' in town too.

### Changes

- Instance Tracker: every time you go in alive, or log in inside, counts as a new instance; only a /reload or a corpse run continues a run.
- Instance Tracker: the daily limit is gone, as the game no longer has one, and 40-man raids don't count toward the hourly limit.
- Instance Tracker: leaving says how many more runs to the next level and the XP per kill, and the window shows when each run frees its place and the group's average level.
- Dungeon Timer: choose the font and outline. "Bosses killed" is a setting, and "Deaths" and "Hide the quest tracker during a run" now start off.
- Chat lines from Super Tweaks start with HST.
- Right-Click Guild Invite is removed.

### Bug Fixes

- Group Finder: a raid's member count no longer overlaps its role icons.

## 5.6.0 (2026-12-06)

### New Features

- Fast Loot: Skip the Bind Confirmation on Rolls. Confirms Need, Greed and Disenchant rolls on bind-on-pickup items without asking.

## 5.5.0 (2026-12-05)

### Hide Ghost Effect

Keeps your screen in color while you're dead or a ghost.

## 5.4.0 (2026-12-02)

### Changes

- Gear Shift shows a check or an X over a slot with a queue, for whether its queue is on. Right-click the slot to turn it on or off.
- Gear Shift hides empty slots when nothing in your bags fits them, and the set button when you have no gear sets.

## 5.3.0 (2026-12-01)

### New Features

- Settings window: "Bar texture" sets one texture for every tweak's bars. Each tweak's texture list has a Global choice, and "Use on every tweak" sets them all to it.

### Changes

- Campfire Helper's bar uses the global bar texture.

## 5.2.0 (2026-11-29)

### Better Battleground Countdown

Replaces the game's countdown bar, for the battleground gates and for /countdown, with one in your own look that changes color as it runs out. Move it in Edit Mode. It starts off.

### Windfury Sound

Plays a sound each time you get an extra attack, such as Windfury or Hand of Justice: a lightsaber swing, or a sound you pick. It starts off.

### Changes

- Dungeon Timer: right-click the timer out of combat to reset the run.
- Dungeon Timer: in Blackrock Spire, Stratholme, Dire Maul and Scarlet Monastery, every boss of the wing you're running shows once one of them dies.

### Bug Fixes

- Auto Release in Battlegrounds no longer sometimes leaves you dead: a release the game turns down is tried again.

## 5.1.0 (2026-11-28)

### Changes

- Gear Shift: a new "Show only on mouseover" setting hides the bar until you hover it.

## 5.0.1 (2026-11-28)

### Changes

- Gear Upgrades shows just the percent change, in green or red.

### Bug Fixes

- Gear Upgrades reads crit and hit that's only for melee and ranged attacks or only for spells, and attack power with a condition after it, such as on Blackhand's Breadth and Cleansed Vilebranch Medallion.
- Gear Upgrades shows "Upgrade" instead of "Empty slot" when your stat weights give nothing for the item you wear.

## 5.0.0 (2026-11-27)

### Zone Levels on World Map

Hovering a zone on the world map shows its level range beside its name, colored for your level. It starts off.

### Changes

- Gear Upgrades: rings and trinkets show how they compare with each one you wear.
- Legacy Tracker, Bank Helper and Loot Roll Tracker are removed.

### Bug Fixes

- Gear Upgrades: items that list healing and spell damage on one line count both.
- Instance Tracker: the tiles along the top of the window no longer overlap the first time it opens.

## 4.16.0 (2026-11-27)

### Overpower Alert

Shows the Overpower icon and plays a sound when a mob dodges you, in any stance, on screen, on the mob's nameplate or only in the combat text. Choose its glow, border and sound. For warriors. It starts off.

### Changes

- Better Scrolling Combat Text: "Overpower!" shows when a mob dodges you in any stance, not only in Battle Stance.

## 4.15.0 (2026-11-24)

### Changes

- Dungeon Timer: killed bosses are greyed out.

### Bug Fixes

- Instance Tracker: coming back into an instance alive continues the run on WoW Forever, unless it was reset.
- Dungeon Timer: coming back into an instance continues the run, unless it was reset.
- Dungeon Timer: "Align the name and clock" now moves the instance name too.

## 4.14.0 (2026-11-24)

### Changes

- Dungeon Timer: new "Width", "Height" and "Align the name and clock" settings. With a height, bosses already killed make room first.
- Dungeon Timer: click a boss's name to target it.

## 4.13.0 (2026-11-24)

### Rep Tracker

A reputation bar for the faction you track, with what you've gained this session and the time to your next standing. Move it in Edit Mode. It starts off.

### Dungeon Timer

Times your dungeon and raid runs boss by boss against your best, with your deaths, the gold you looted and what your loot is worth. It starts off.

### Super Auction House: Posting Rules

Groups and single items can have posting rules: a minimum, normal and maximum price, what to do below your minimum, duration, starting bid, and how many to keep on sale and in your bags. Prices can be formulas, such as "usual * 80%".

### Super Auction House: Sniper and Crafting Queue

A Sniper view in Shopping keeps searching for auctions at or under your prices. Crafting has its own tab, with a queue of recipes to keep in stock and a key to craft the next one.

### New Features

- Super Auction House: Disenchant. Lists gear worth more as materials, and disenchants it one click at a time.
- Super Auction House: Other Characters. Tooltips can show how many your other characters have, and shopping lists can count their items as yours.
- Super Auction House: Priced Low. The Auctions tab marks auctions priced low, and Cancel Next takes them so you can post them for more.
- Super Auction House: Mail and Vendor Rules. A group's rules can mail it to a character through Mail Expiry & Alt List, or sell it to vendors.

### Changes

- Super Auction House: dropdowns are easier to see, buttons show their keys, and the Shopping side panel's view is picked from a dropdown.
- Super Auction House: list alerts and the Sniper count searches by part of a name, and ones priced with a formula.
- Group Finder: picking an activity the last search didn't cover searches for it.
- Better Scrolling Combat Text: "Off" for enemy damage also hides the game's own damage numbers.
- Settings that do nothing while their parent setting is off are greyed out, section names match across tweaks, and sound buttons all say "Play sample".
- Previews no longer have captions under them, and tweak summaries are shorter.
- Quest Item Button, Chat Spam Filter, Gear Upgrades, XP Tracker, Instance Tracker and Mail Expiry & Alt List do less work.

### Bug Fixes

- Super Auction House: "Price for the whole stack" and prices on vendor and auction listing tooltips now work.
- Super Auction House: small windows no longer cut off or overlap the Selling tab's buttons, the cards or the Auctions table.
- Super Auction House: taking auction mail stops with a message when the game won't hand a letter over.
- Group Finder: groups whose leader's name arrives late are listed again.
- Instance Tracker: counts a kill when the game hides the XP message, and keeps the run when the game can't report the instance for a moment.
- Gear Upgrades counts lines like "+10 Fire Resistance" and "+20 Fire Spell Damage".
- Aura Reminders no longer shows reminders while it's off.
- Gear Shift: an item swapped out from the menu can be picked again, a swap waiting for the fight to end isn't lost while you hold an item, situations work with the bar hidden, and profile strings keep every slot.
- Importing a profile string can no longer break the Loot Window's background color.
- Auto-Invite Customers no longer invites someone who's already in your group.
- Restock at Vendors no longer repeats the low ammo warning while you drag "Warn below (ammo left)".
- Better Breath Meter shows a timer that was already running at its real value after a loading screen.
- Appearance Collector no longer keeps asking for an item the game can't load.
- Minimap Button: the settings preview follows the button when you drag it.
- Instance Tracker's "Clear history" confirmation reads correctly.
- Settings search says "1 more setting matches" when there's one.

## 4.12.0 (2026-11-22)

### Loot Roll Tracker

A box beside the group loot rolls lists who chose Need, Greed or Pass on each item as they choose, then their rolls and the winner. Move it in Edit Mode. It starts off.

## 4.11.2 (2026-11-22)

### Bug Fixes

- Group Finder: the Find tab lists every group again, not only a couple.
- Auto-Decline Party Invites: friends and guildmates are let through by character again, not only by name.

## 4.11.1 (2026-11-19)

### Bug Fixes

- Gear Shift: gear the game refuses to swap, such as a mount's trinket when a fight starts as you dismount, now swaps once it can.

## 4.11.0 (2026-11-17)

### New Features

- Gear Shift: Spec Button. A button on the bar switches to your other talent spec. Name each spec and pick its icon on the Specs page.

## 4.10.0 (2026-11-17)

### New Features

- Settings: Pinned Tweaks. Point at a tweak in the settings window and click the pin beside its switch. Pinned tweaks show first, in their own Pinned category.
- XP Tracker: Colored Numbers. Text around the bar is grey, with its numbers in your class color, rested numbers in blue and quest numbers in orange. Choose the colors on the Text page.

### Bug Fixes

- Aura Reminders: the "Out of melee range" reminder now shows when your target is out of melee range.

## 4.9.0 (2026-11-17)

### New Features

- Super Auction House: Take Sales and Returns. Buttons above the inbox take your auction sales, your returns, or both. Purchases stay in the mailbox.

### Changes

- Gear Upgrades: the Fury scale uses Sixty Upgrades' Fury weights.

### Bug Fixes

- Gear Upgrades: upgrade arrows show in EllesmereUI Bags, at the bottom right.

## 4.8.0 (2026-11-16)

### New Features

- Aura Reminders: Out of Melee Range. A reminder that shows in combat while your target is out of reach of your melee attacks, after a wait you choose.

### Bug Fixes

- Guild Message Popup: no longer causes an "Interface action failed" message in combat.

## 4.7.3 (2026-11-16)

### Bug Fixes

- Group Finder: the Who tab shows the players it found.

## 4.7.2 (2026-11-16)

### Bug Fixes

- Group Finder: the Who tab no longer stays empty, and its searches work.
- Aura Reminders: a buff someone else cast on you, such as a stronger Battle Shout, no longer shows as missing.
- Aura Reminders: a buff's group version counts, such as Gift of the Wild for a Mark of the Wild reminder.

## 4.7.1 (2026-11-15)

### Bug Fixes

- Group Finder: the Who tab's searches work again.

## 4.7.0 (2026-11-15)

### New Features

- Super Auction House: Leveling Plans. The Recipes view lists a 1-300 leveling path for each crafting profession, with what each step costs. Click a step, or Everything, to search its materials and buy them with Buy Next.

## 4.6.1 (2026-11-15)

### Bug Fixes

- Super Auction House: shift-clicking a saved price links the item in chat instead of typing "item:871".

## 4.6.0 (2026-11-15)

### Group Finder

A new Looking For Group window. Find groups and players by the role they need, playstyle and activity, see every member's class, role and level, whisper or invite in one click, list yourself or your group, and run /who with quick filters. It starts off.

### Changes

- Super Auction House and Instance Tracker: clicking outside a dialog closes it.
- Super Auction House, Loot Window and the settings window: every close and clear button uses the same X.

### Bug Fixes

- Gear Shift: its buttons can be pointed at and clicked when the bar sits next to your action bars.

## 4.5.0 (2026-11-15)

### New Features

- Gear Shift: Menu Direction, Opacity and Cooldown Text. Choose which way its menus open, set the bar's opacity, and turn off or restyle the cooldown numbers: font, size, outline and color.

## 4.4.0 (2026-11-15)

### Gear Upgrades

Item tooltips show how much an item would improve on your gear, scored with stat weights for your talents. Hit, expertise and defense caps are counted from your own stats, and upgrades in your bags and the best quest reward get a green arrow. It starts off.

### New Features

- Gear Upgrades: Stat Weights. Built-in stat weights for every spec. Edit them stat by stat, or import and export your own.

### Changes

- The settings window groups tweaks into new categories: Leveling, Quests, Combat, Gear & Bags, Loot & Vendors, Dungeons & PvP, Accept & Decline, Chat, Guild & Mail, Interface and Sound.

## 4.3.2 (2026-11-14)

### Bug Fixes

- Super Auction House: Glove Enchants and Gloves show in English in the Recipes list.

## 4.3.1 (2026-11-14)

### Bug Fixes

- Gear Shift: mount gear comes off after every kind of dismount, including gathering and opening things.

## 4.3.0 (2026-11-14)

### Super Auction House: Recipes

A new Recipes view in the Shopping tab lists every recipe and enchant with what its materials cost. Click one to search its materials, then buy them with Buy Next.

### Bug Fixes

- Gear Shift: charging off your mount swaps your mount gear back before the fight starts.

## 4.2.0 (2026-11-13)

### Auto-Invite Customers

Invites and whispers players who ask in trade chat for a portal, an enchant or a craft you offer.

### Changes

- Super Auction House: posts for 8 hours by default.

## 4.1.0 (2026-11-13)

### Gear Shift

A bar of your gear slots: hover one to swap in another item from your bags, queue trinkets so the next ready one goes on, and put on gear when you mount, swim, eat or rest.

## 4.0.0 (2026-11-13)

### Super Auction House: Buy Next, Charts and Watchlist

Buy a shopping list one key press at a time, see price charts on the buy screen and on each item's page, and keep a watchlist that tells you when a price drops.

### Aura Reminders

Blinks your own text when a buff is missing or running out, or a proc is up.

### Hide Warlock Pet Chatter

Hides what warlock pets say, in chat and over their heads.

### New Features

- Super Auction House: Shopping. Type limits with a name, such as "ore <50s" or "x40", and remove them as chips. The Shopping tab opens on your recent searches, lists and watched items, and the buy screen can buy everything up to a price.
- Super Auction House: Selling. "Never post below", "Keep N on sale", "Like last time" and a list view.
- Super Auction House: Auctions. Undercut, Expiring, Sold and With bids views, bids, and cancel all of an item. The tab opens away from an auction house too.
- Super Auction House: Sold Alerts. Says in chat when an auction sells, and at login what ended while you were away.
- Super Auction House: History and Prices. History adds flips and net worth. The Prices tab adds a market browser, quick scans, smart lists and Recipes.
- Super Auction House: Tooltips. Tooltips show the best price and the change from the usual price, and a recipe's own price apart from what it makes.
- Auction Prices in Other Tweaks. Sell Junk, Sell Clutter, Bag Cleaner, Instance Tracker and Quest Reward Value can use Super Auction House's prices, each with its own setting, off at first.
- Mail Expiry & Alt List: Send a Selling Group. "Send a Selling group" fills a letter with that group's items.

### Changes

- Group Finder Whispers is removed.

## 3.12.1 (2026-11-12)

### Bug Fixes

- Better Tooltips: "Class after level" no longer stops working on a player's tooltip, such as your own, after it redraws.

## 3.12.0 (2026-11-12)

### New Features

- Better Tooltips: Class After Level. A player's class shows after their level, with their race on the line under it. Turn it off with "Class after level".

## 3.11.0 (2026-11-11)

### New Features

- Super Auction House: Shopping Categories. The Shopping tab's sidebar has a Categories view beside Lists and Recent, with the auction house's categories. Click one to search it, such as Armor, Plate, Feet, or type in the box to search inside it.

### Changes

- Super Auction House: "Share prices with these characters" is removed. It didn't work.

### Bug Fixes

- Super Auction House: "Current prices" on the Selling tab stops loading as soon as the game has sent every auction.

## 3.10.1 (2026-11-11)

### Bug Fixes

- Super Auction House: with the window open, your Hearthstone and other items that can't be auctioned can be used from your bags.

## 3.10.0 (2026-11-11)

### New Features

- Faction Tracker: Players in Nearby Fights. Players that the mobs and enemies near you are fighting are counted too, without their nameplate showing.

### Changes

- Faction Tracker: nothing is counted or shown while you're on a flight path.
- Instance Tracker: on WoW Forever, going back into an instance alive starts a new run, so a reset instance or another wing isn't added to the run before it. A corpse run back continues the run.
- Auto Accept Summons: summons the game asks you to confirm with a warning are left to you.
- Sell Clutter Automatically: on WoW Forever, clutter is kept while a quest header in your quest log is collapsed, as on Classic Era.

### Bug Fixes

- Settings window: the previews of Train All, Repair Automatically and Restock at Vendors no longer raise an error.
- Settings window: the search leaves out settings of a hidden section.
- Super Auction House: the Selling list fills in by itself when the game is slow to load your bag items.
- Super Auction House: no more error after posting the last of an item.
- Super Auction House: "Ask before posting at a low price" also asks about auctions with only a starting bid.
- Super Auction House: a material several tracked recipes need is searched for with the full amount.
- Sell Clutter Automatically: a bound item the game hasn't loaded yet is kept.
- Game Settings: a backup keeps your own value of a setting this tweak is holding.
- Hide Quest Tracker: turning on "In combat" during a fight no longer leaves the tracker in the wrong state.
- Instance Tracker: a level-up no longer counts XP twice, and group members aren't left out of a run.
- Instance Tracker: a level-up and large amounts of gold fit in their columns, and the instance filter resets when its instance has no runs left.

## 3.9.0 (2026-11-10)

### New Features

- Super Auction House: Shared Prices. Name a character from each of your game accounts in "Share prices with these characters", on both accounts. While both are online, the prices one of them saves are saved by the other too, a full scan included.
- Faction Tracker: Right-Click Reset. Right-click the count on screen, out of combat, to start that zone's count over.
- Faction Tracker: Hide in Cities and Inns. The count on screen hides in cities and inns. Turn off "Hide in cities and inns" to keep it.

## 3.8.0 (2026-11-09)

### Faction Tracker

Counts the Alliance and Horde players you come across in each zone. The count for the zone you're in shows on screen, and chat can say it when you enter. /hst factions lists every zone. It starts off: turn it on under Group & PvP.

### Changes

- Borders and dividers are a whole number of screen pixels thick at any UI scale: XP Tracker, Better Breath Meter, Druid Mana in Forms, Campfire Helper, Better World Refresh, Quest Item Button, Sell Clutter's bag marks, the Loot Window, Guild Message Popup, Bank Helper, Instance Tracker, Super Auction House and the settings window.
- Border size settings count screen pixels when EllesmereUI is loaded, as its own borders do.
- Super Auction House: materials keep the copper in their prices. Only gear posts in whole silver.
- Super Auction House: a set undercut of half an item's price or more undercuts by 1 copper instead (1 silver for gear).
- Instance Tracker: deleting runs or clearing the history no longer lowers the hour's and day's counts.
- Instance Tracker: its open window repaints once a second during a run, not on every kill, loot and coin.
- Sell Junk Automatically: right after you log in, waits for your quests to load before selling grey items.
- Bag Cleaner: no longer offers materials Sell Clutter never sells.

### Bug Fixes

- Settings window: the logo keeps the theme's color at large sizes.
- Settings window: a profile with a long run of spaces in its name, a file path or a word list no longer freezes the game.
- Settings window: an item list holding something that isn't an item no longer breaks its page.
- Super Auction House: confirming "Post at X?" posts only the item, price and quantity it asked about.
- Super Auction House: a shopping list's result count leaves out the rows for what wasn't found.
- Super Auction House: another addon's search no longer replaces your shopping list of the same name.
- Super Auction House: deleting a realm's prices no longer leaves a copy of them behind.
- Instance Tracker: a reset instance is told apart once you target or mouse over a mob in it, and going back into the same one later isn't another entry.
- Better Scrolling Combat Text: the death of a friendly target no longer shows a damage number.
- Better Tooltips: item and spell IDs show as soon as you choose a profile with them on.
- Quest Marks & Rare Alerts: no more Lua error when the game hides a nameplate's state from addons.
- Chat Spam Filter: choosing a profile with no muted guilds no longer forgets the members of guilds your other profiles mute.
- Mail Expiry & Alt List: recognizes your characters typed as First-Surname on WoW Forever.

## 3.7.0 (2026-11-09)

### New Features

- Quest Reward Value: marks the reward that sells for the most in the quest log too.

### Changes

- Better Breath Meter, Campfire Helper, Guild Message Popup and Quest Marks & Rare Alerts: "Play a sound" plays on the Master channel, so you hear it with sound effects off.
- Better Scrolling Combat Text: hidden numbers in dungeons and raids are shortened like the rest (12.3k, 1.2m).
- Better Tooltips: the health text in dungeons and raids is shortened like the rest.
- Sell Junk Automatically: keeps grey items a quest needs or an equipment set holds.
- Sell Clutter Automatically: items on your Restock list are kept.
- Sell Clutter Automatically: Always sell items in an equipment set, or that a RestedXP guide needs, are kept.
- Bag Cleaner: keeps gear Sell Clutter keeps for its look.
- Bag Cleaner and Bank Helper: items a RestedXP guide needs are kept only while "Keep what its guides will need" is on.
- Super Auction House: asks before cancelling an auction you clicked.
- Super Auction House: alt-right-click buys show the price rise and ask for the typed quantity, as Shopping does.
- Super Auction House: History names your characters by their whole name on WoW Forever.
- Bag Tweaks: the combined bags description points to the game's options, where WoW Forever moved the setting.

### Bug Fixes

- Settings window: "Money as letters (1g 1s 1c)" now covers every amount: the Loot Window, tooltips, chat lines, previews and Super Auction House's price boxes.
- Better Scrolling Combat Text: no more Lua error at login when the character's own profile is picked as it loads.
- Better Scrolling Combat Text: the sample hits use school colors only when "Color spells by school" is on.
- Sell Junk Automatically: keeps your Never sell items while Sell Clutter is off.
- Sell Junk Automatically: "Sell All Junk without asking" leaves the game's confirmation up when the button would sell an item Sell Junk keeps.
- Sell Clutter Automatically: the preview lists the items sold when "List every item sold" is on.
- Sell Clutter Automatically and Sell Junk Automatically: the previews say "1 item", not "1 items".
- Bag Cleaner: waits for quest data before offering anything to delete.
- Bank Helper: waits for quest data before listing items.
- Super Auction House: "Auction listings" off now leaves prices off the rows in its own window too.
- Super Auction House: no longer posts with a buyout equal to the starting bid.
- Super Auction House: its keys are let go while the game's auction window is up.
- Super Auction House: tooltip prices worked out before an item loaded are no longer kept.
- Super Auction House: "Show favorites you have none of" and "Key for Cancel Next" apply as soon as you change them.
- Appearance Collector: tooltips only mark the looks "Which looks" asks for.
- Campfire Helper: tooltip times match the countdown on screen.
- Campfire Helper: uses a font or bar texture another addon registers after login.
- Combo Points on Nameplates: empty points show while the game hides the count.
- Quest Marks & Rare Alerts: the preview follows the quest marker settings.
- Aura Sounds: Play sample plays the sound you chose.
- Auto-Decline Shared Quests: the chat line names the whole character.
- Instance Tracker: group members who share a first name are both recorded.
- Loot Window: "Vendor price" and "Most items at once" apply to the lines already listed.
- Quest XP in Quest Log: the reward on hover is written as the title writes it.
- XP Tracker: the tweak list preview follows the bar's orientation, fill direction, spark and decimals.
- Mail Expiry & Alt List: turned off at the mailbox, it no longer reads mail expiry away from it.

## 3.6.0 (2026-11-09)

### Instance Tracker

Records each dungeon and raid run: how long it took, the XP, gold, kills, deaths, reputation and loot it gave, and who came along. Its window shows your runs, totals per instance, a run's details and how many instances you've entered against the hourly and daily limits. /hit opens it.

### Bank Helper

At the bank, a list beside the bank window of what in your bags you could put away: crafting materials, gear and recipes you can't use, food and potions above your level, and items you already keep in the bank. Click one to bank it, or Bank all.

### New Features

- Settings window: "Money as letters (1g 1s 1c)" shows every price as letters instead of coin icons.

### Changes

- Money in chat, tooltips and dialogs is written as 47g 21s 14c.

### Bug Fixes

- Super Auction House: prices draw with real coin icons again, lined up with the amounts.
- Super Auction House: posting no longer fails with "Internal auction error" on WoW Forever; prices post in whole silver.
- Super Auction House: Current prices stops loading for an item with no auctions.
- Bag Cleaner: prices under slots draw with real coin icons again.

## 3.5.2 (2026-11-08)

### Bug Fixes

- Super Auction House: buying an item out works again.
- Super Auction House: the coin icons in prices line up with the amounts.
- Campfire Helper: no more error when hovering its icon in combat.

## 3.5.1 (2026-11-08)

### Bug Fixes

- Super Auction House: sales and purchases no longer show twice in History, and ones already doubled are merged.

## 3.5.0 (2026-11-07)

### Super Auction House

Opens its own window at the auction house, with shopping lists, a selling screen that undercuts for you and a history of your sales and purchases. Scan the auction house to see prices on item tooltips anywhere.

## 3.4.1 (2026-11-06)

### Bug Fixes

- Better Tooltips: a player's name no longer shows a server's internal name after it on WoW Forever.

## 3.4.0 (2026-11-06)

### Changes

- Elite & Rare Markers is now Quest Marks & Rare Alerts. The game's nameplates mark elite and rare mobs themselves, so the dragons are gone: turn on the rarity icon in the game's nameplate settings if you don't see them.

## 3.3.2 (2026-11-05)

### Bug Fixes

- Settings window: the text on filled buttons such as "Turn on" could be missing.

## 3.3.1 (2026-11-05)

### Bug Fixes

- Better Tooltips: the guild line no longer shows a server's internal name after the guild on WoW Forever.

## 3.3.0 (2026-11-05)

### Bag Cleaner

Shows your free bag slots and your cheapest items by vendor price, wherever you place it in Edit Mode. Click an item to delete it, or right-click it to never see it here again.

### Bug Fixes

- Right-Click Guild Invite: the game blocks addons from sending guild invites, so it now fills in your chat line and Enter sends the invite.

## 3.2.0 (2026-11-03)

### New Features

- Upgrade Spell Ranks: New Spells on Your Bars. A spell you learn goes on an empty action button, now that the game no longer puts it there. Turn it off with "Put new spells on your bars".

### Bug Fixes

- Swing Timer Style: the out-of-range color waits for the swing to end, as the game's dimming now does.
- Better World Refresh: the chat line and alerts for a waiting refresh no longer repeat when the game announces it again.

## 3.1.0 (2026-10-20)

### New Features

- Settings: Category Sidebar. The sidebar lists the categories, and clicking one scrolls the tweak list to it. Each tweak has one switch.
- Settings: Essentials Tab. Tweaks with several pages open on an Essentials tab with their main settings and a link to each other page.
- Settings: CPU Graph. A graph in the sidebar shows how much time Super Tweaks takes each frame. Turn it off with "CPU graph" in the cog's page.

### Changes

- Settings: the path at the top of a tweak's page takes you back to its category or page.

### Bug Fixes

- Better Scrolling Combat Text: your old "Damage over time" choice now carries over to the game's "Log Periodic Effects" option.
- Better Scrolling Combat Text: the preview's mana gain says "Mana" again instead of 0.
- Settings: Loot Window's font list says "Game font" and Better Scrolling Combat Text's says "Combat text font", whichever you open first.

## 3.0.1 (2026-10-16)

### Changes

- Better Scrolling Combat Text: the "Damage over time" switch is gone, and your choice carries over to the game's own "Log Periodic Effects" option.
- Aura Sounds: "A blessing fades" names Salvation and Mass Salvation, as the game now calls them.

### Bug Fixes

- Better World Refresh: "Refresh now" during combat says it can't, instead of leaving the bar stuck on "Refreshing".
- Better World Refresh: the bar goes away when the game calls a world refresh off.
- Better Scrolling Combat Text: turning off the game's "Show Damage" option now sticks.

## 3.0.0 (2026-10-15)

### Settings: Themes

Behind the new cog beside the close button, pick the settings window's look: Graphite, the new default, accented in your class color; Ember, the old look; or Moonwell. The logo and the Minimap Button match it.

### New Features

- Settings: Window Settings. The cog's page can turn off "Animate previews" and "Play click sounds", and picks the chat window tweaks' messages show in. The New Patch Dot switch, "Reset window" and the starting points are there too.
- Campfire Helper: Hide the Reminder. Middle-click the "No camp buffs" reminder to hide it until you reload.

### Changes

- Better Tooltips: "Show how many you have" now starts off. Turn it on to get item counts back.
- Better World Refresh: "Refresh by itself" now starts at "Never".
- Campfire Helper: starts near the top of the screen instead of the middle. If you moved it, it stays where you put it.
- Settings: a setting's description shows when you point at it, and names, choices and descriptions are shorter.
- Settings: the previews of Quest Progress Sounds, Fast Loot, Bag Tweaks, Battleground Alerts, Guild Message Popup, Better World Refresh, Swing Timer Style and Aura Sounds show just the preview.
- Patch notes: shorter lines, titled new features, and highlights no longer repeated in the lists.

### Bug Fixes

- Better Scrolling Combat Text: the combo points notice no longer errors on PvP targets.
- Better Scrolling Combat Text: spell alerts still hide once used after you change a setting.
- Chat Spam Filter: turning it off during Find members no longer sends your /who answers to the Who window.
- Consumable Macros: turned off and back on, Feed Pet asks again what your pet eats.
- Quest Item Button: turned off and back on, it shows the right item and your current key.
- Loot Window: the border is sharp at any scale from the first window.
- Better Breath Meter: the settings preview no longer turns black or loses its "Breath" label.
- Settings search shows each setting's description as it is now.
- Patch notes: the Quest Mobs and Guild Message Popup font entries open their settings.

## 2.1.0 (2026-10-14)

### Swing Timer Style

The game's swing timer in your own colors and texture, with a color of its own while your target is out of range. Bars can hide while they aren't swinging, so the melee and ranged bars share a spot. Starts off.

### Elite & Rare Markers: Quest Mobs

On WoW Forever, a quest mark beside the mobs your quests need.

### Better Tooltips: Item Counts

Item tooltips say how many you have in your bags, bank and, on WoW Forever, account bank.

### New Features

- Better Tooltips: Health Colors. The health bar can go from green to red as health drops, also in combat and dungeons.
- Chat Spam Filter: Muted Guilds. Mute whole guilds by name. Their members are recognized as you see them, in your group and with /who.

### Changes

- Better Tooltips: the Alliance or Horde line is now a see-through faction logo in the tooltip's corner. Under Faction, choose a line in the faction's color or the game's own.
- Better Tooltips: the health bar updates when health changes instead of ten times a second.
- Better Tooltips: the settings preview follows every setting.

### Bug Fixes

- Better Scrolling Combat Text: big numbers on nameplates keep their outlines whole on 4K screens.

## 2.0.1 (2026-10-13)

### Bug Fixes

- Better Tooltips: no more "blocked from an action only available to the Blizzard UI" message at login on WoW Forever. Recent Allies lines show once you've opened the Social window's Recent Allies list.

## 2.0.0 (2026-10-13)

### Campfire Helper

On WoW Forever, a campfire on screen shows when you're near a fire, counts down the minute you sit, and keeps your camp buffs' time left up, blinking as they run out.

### Better World Refresh

On WoW Forever, a countdown bar to the world refresh, with alerts, click to refresh and a key binding. It can refresh for you at a safe moment. Starts off.

### Appearance Collector

On WoW Forever, a mark on gear whose look you haven't collected, in your bags, at vendors, in the Loot Window and in tooltips. Sell Clutter Automatically keeps that gear.

### Profiles: Share Your Profile

Export your profile as text to share it, and import one from someone else.

### New Features

- Battleground Alerts. How long you have left to enter a battleground, a taskbar flash as the invite runs out and as the gates open, and the result in chat.
- Quest Item Button. One button and a key for the usable item of the quest you're on. Starts off.
- Quest Progress Sounds. A sound when you finish a quest objective, and another when the quest is ready to turn in. Starts off.
- Aura Sounds. A sound when buffs or debuffs you choose appear, stack or fade, with presets for every class. Works in combat and dungeons. Starts off.
- Druid Mana in Forms. Your mana under the player frame in cat and bear form.
- Combo Points on Nameplates. Your combo points on your target's nameplate, for rogues and for druids in Cat Form.
- Legacy Tracker. On WoW Forever, says in chat how many Legacy points each challenge gives and how many you have to spend. /hst legacy opens the Legacy window.
- Better Tooltips: Recent Allies. On WoW Forever, players in your Recent Allies show where and when you last played together, and your note on them.
- Game Settings: More Switches. Switches for settings WoW Forever's options don't show: threat percentage, target frame debuffs, item comparison, outlines, the navigation marker, map fade, automatic quest tracking and the Praise the Sun banner.
- Consumable Macros: Pet and Weapon Macros. A Feed Pet macro for hunters, and Main Hand and Off Hand macros with your best stone, oil or poison.
- Restock at Vendors: Tracked Recipes. Buys the vendor reagents for the recipes you track, for as many crafts as you choose.
- Better Scrolling Combat Text: Crit Shake. Critical hits can shake, and scroll areas have Horizontal and Vertical sliders. With the game's own numbers, choose whether they fly out to the sides and which hits show.
- Guild Message Popup: Font
- Better Breath Meter: Text Color
- Settings: Resizable Sidebar. Drag the edge of the settings window's sidebar to resize it.

### Changes

- Better Scrolling Combat Text: damage to enemies uses the game's own numbers by default. Numbers on nameplates are still under Enemies > Show.
- Better Scrolling Combat Text: the Spell icons setting is gone; spell alerts and aura notices show as text.
- Settings: options that don't apply to your choices are hidden, and long lists such as Chat Spam Filter's words get taller boxes that wrap and scroll.
- Settings: the previews of Better Scrolling Combat Text, Fast Loot, Loot Window, XP Tracker, Better Breath Meter, Guild Message Popup and Mail Gold Guard follow every setting.
- Settings: shorter, clearer setting descriptions, chat messages and tooltips.

### Bug Fixes

- Better Scrolling Combat Text: damage numbers keep their last digit.
- Mail Gold Guard: returns the mail you clicked even when another looks just like it.
- Better Breath Meter: turning it off mid-dive brings back the game's breath bar.
- Profiles: on WoW Forever, switching profiles on one character no longer changes the profile other characters with the same first name start with.
- Settings search: the arrow keys scroll to the highlighted result.

## 1.2.1 (2026-10-12)

### Changes

- XP Tracker: the EUI / Inter preset is gone. Your current look stays.

### Bug Fixes

- On WoW Forever, characters with the same first name no longer share XP Tracker times, Guild Message Popup's last message, Game Settings' saved settings and Mail Expiry & Alt List's records.
- On WoW Forever, surnames are recognized: Auto-Decline's "Let through" friends, Mail Gold Guard's own characters, guild notes on tooltips and Right-Click Guild Invite all match "First Surname", and the tooltip's target line shows it.
- Mail Expiry & Alt List: alts are listed by the full name the To: field takes. On WoW Forever, each alt reappears once you log in on it.
- Auto-Decline Battle.net Friend Requests: no longer turns down in-game friend requests on WoW Forever.
- Better Scrolling Combat Text: combo point notices keep up when you switch targets.
- Hide Issue Reporter: unavailable outside the beta and test clients.

## 1.2.0 (2026-10-12)

### Settings: Overview Button

Pages with sub-pages, such as Better Scrolling Combat Text's Notices, start their row of buttons with Overview, which takes you back to the page's own settings.

### Changes

- Hide Issue Reporter: now starts off. If you never changed it, the Issue Reporter button shows again; turn the tweak on to hide it.

### Bug Fixes

- Fast Loot: without EllesmereUI, the Outline setting shows Outline instead of an empty choice.
- Consumable Macros: the preview's labels fit under their buttons.

## 1.1.0 (2026-10-11)

### Welcome Card

The tweak list opens with a welcome card: keep the defaults, add the leveling set (Auto Accept & Turn In Quests, Skip NPC Chat, Sell Junk Automatically, Repair Automatically, Fast Loot, Upgrade Spell Ranks and Auto-Equip Bags), or start with every tweak off.

### New Features

- First Login Message. The first time you log in, a chat line says how many tweaks are on and how to choose yours.

### Changes

- Auto-Decline Guild Charters: now starts off, like the other Auto-Decline tweaks.
- Elite & Rare Markers: the rare alert is silent unless you turn on "With a sound".
- Guild Message Popup: "At login, only if changed" now starts on, so the same message doesn't pop up at every login and /reload.
- XP Tracker: "Click-through" now starts on, so clicks and camera drags reach the world behind the locked bar. Turn it off for the tooltip and right-click settings.
- Quest XP in Quest Log: says it needs Questie on WoW Forever, which doesn't tell addons how much XP a quest gives.
- Minimap Button: starts in a new spot, clear of other addons' minimap buttons.

### Bug Fixes

- XP Tracker: no longer prints your /played time in chat at every login.
- Text in a font you don't have installed uses your game language's font, so Russian, Korean and Chinese text no longer shows blank.
- Elite & Rare Markers: no second marker beside the game's own on Classic Era nameplates.

## 1.0.0 (2026-10-11)

First release. Opinionated and highly optimized quality-of-life tweaks for WoW Forever in one neat package.

### New Features

- Leveling. XP Tracker, Kills to Level, Quest XP in Quest Log, Screenshot Level-Ups, Upgrade Spell Ranks and Train All.
- Quests & NPCs. Auto Accept & Turn In Quests, Skip NPC Chat, Quest Item Sparkle, Quest Reward Value and Hide Quest Tracker.
- Loot & Vendors. Loot Window, Movable Loot Rolls, Fast Loot, Sell Junk Automatically, Sell Clutter Automatically, Repair Automatically and Restock at Vendors.
- Items & Mail. Consumable Macros, Mail Expiry & Alt List, Mail Gold Guard, Auto-Equip Bags and Bag Tweaks.
- Group & PvP. Auto Accept Summons, Auto Accept Resurrection, Auto Release in Battlegrounds and Group Finder Whispers.
- Social. Right-Click Guild Invite, Guild Message Popup and Chat Spam Filter.
- Auto-Decline. Battle.net friend requests, duels, guild charters, join requests, party invites and shared quests, letting friends, guild or community members through if you choose.
- Interface. Better Tooltips, Better Scrolling Combat Text, Better Breath Meter, Elite & Rare Markers, Error Message Filter, Minimap Button, Game Settings and Hide Issue Reporter.
- Sound. Mute Mount Sounds and Mute Custom Sounds.
- Settings Window. Search, previews of what each tweak does, and profiles. Type /hst to open it.
- Patch Notes. Click the version beside the settings window's title. A blinking dot there means there's something new; New Patch Dot, at the top of the notes, turns it off.
