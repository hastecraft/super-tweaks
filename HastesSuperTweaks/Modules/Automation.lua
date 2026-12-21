-- Automation: quests, NPC chat, summons, resurrection, vendor sales (shared) and repairs.
-- Holding Shift skips any of them for that moment.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret, Listen = ns.IsSecret, ns.Listen

-- Gives a module profile settings and a one-page settings screen.
local function Settings(module, defaults, args)
    ns.Configure(module, defaults, function(m) return ns.OnePage(m.info.name, "settings", "Settings", args(m)) end)
end
local function Toggle(module, key, name, order, desc, extra)
    return ns.Option(function() return module.db.profile end, "toggle", key, name, order, ns.With({ desc = desc }, extra))
end

local Money = ns.Money

-- Plays a preview popup's countdown: the picked button is pressed when it runs out.
local function Countdown(frame, popup, seconds)
    local pressed
    ns.Widgets.Loop(frame, seconds + 3, function(t)
        local now = t >= seconds
        if now == pressed then return end
        pressed = now
        popup.buttons[popup.pick]:SetLit(now)
        popup.mark:SetShown(now)
    end, seconds + 1)
end

---------------------------------------------------------------------------
-- Quest & NPC Automation (Auto Accept & Turn In Quests + Skip NPC Chat)
---------------------------------------------------------------------------
local Q = HST:NewFeature("AutoQuests", {
    name = "Quest & NPC Automation", category = "quests", order = 1, enabledByDefault = false, command = "quests",
    summary = "Accepts and turns in quests, and skips NPC chat straight to services.",
    examples = { "accept", "turnIn", "skipGossip" },
    description = "Accepts quests, turns them in, and skips NPC chat straight to flight maps, banks, vendors and "
        .. "trainers when that's all an NPC offers. Hold Shift to do it yourself.",
})
ns.AutoQuests = Q
Settings(Q, { accept = true, turnIn = true, skipGossip = true }, function(m) return {
    accept = Toggle(m, "accept", "Accept quests", 1, "Picks up new quests, except repeatable ones."),
    turnIn = Toggle(m, "turnIn", "Turn in quests", 2,
        "Hands in finished quests, except ones with a choice of rewards, a gold cost, or that repeat."),
    skipGossip = Toggle(m, "skipGossip", "Skip NPC chat", 3,
        "Opens flight maps, bank, vendor and trainer windows right away when that's all an NPC has to offer."),
} end)

Q.info.pagePreview = false -- its preview shows in the tweak list, not on its settings page

-- Settings preview: a quest giver's quests, picked up and handed in for you as the settings allow.
function Q.info.preview(frame)
    local W = ns.Widgets
    if not frame.hstDone then
        frame.hstDone = {}
        local panel = W.Panel(frame, 214, 70)
        panel:SetPoint("CENTER")
        local npc = W.Text(panel, "GameFontNormal")
        npc:SetPoint("TOPLEFT", 10, -9)
        npc:SetText("Marshal Dughan")
        for i, quest in ipairs({ { "Available", "The Fargodeep Mine", "Accepted" }, { "Active", "Wanted: Hogger", "Turned in" } }) do
            local y = -12 - i * 18
            local icon = W.Icon(panel, "Interface\\GossipFrame\\" .. quest[1] .. "QuestIcon", 16)
            icon:SetPoint("TOPLEFT", 10, y)
            local title = W.Text(panel, "GameFontHighlightSmall")
            title:SetPoint("LEFT", icon, "RIGHT", 4, 0)
            title:SetText(quest[2])
            local done = CreateFrame("Frame", nil, panel)
            done:SetSize(80, 16)
            done:SetPoint("TOPRIGHT", -8, y)
            W.Mark(done, true, 14):SetPoint("RIGHT")
            local text = W.Text(done, "GameFontHighlightSmall", { 0.25, 0.75, 0.25 }, "RIGHT")
            text:SetPoint("RIGHT", -17, 0)
            text:SetText(quest[3])
            frame.hstDone[i] = done
        end
    end
    local p = Q.db.profile
    frame.hstDone[1]:SetShown(p.accept)
    frame.hstDone[2]:SetShown(p.turnIn)
    W.Loop(frame, 4, function(t)
        for i, done in ipairs(frame.hstDone) do done:SetAlpha(W.Window(t, 0.4 + i * 0.6, 3.8, 0.2)) end
    end)
end

-- Auto-Decline's Shared Quests is on: quests from group members it doesn't let through are left alone.
local function SharesBlocked()
    local block = ns.AutoDecline
    return block ~= nil and block:BlocksSharedQuests()
end
local function BlockedShare() return SharesBlocked() and ns.AutoDecline:ShouldDeclineSharedQuest() end

-- Repeatable quests (reputation and cloth turn-ins, dailies) are left to you. questID nil or 0 is unknown.
local function Repeatable(questID)
    if not questID or questID == 0 or not (C_QuestLog and C_QuestLog.IsRepeatableQuest) then return false end
    local ok, repeatable = pcall(C_QuestLog.IsRepeatableQuest, questID)
    return ok and repeatable == true
end

-- True when the quest log has no room for another quest.
local function QuestLogFull()
    if not (MAX_QUESTS and C_QuestLog and C_QuestLog.GetNumQuestLogEntries) then return false end
    local _, quests = C_QuestLog.GetNumQuestLogEntries()
    return (quests or 0) >= MAX_QUESTS
end

function Q:Eligible(action)
    local p = self.db.profile
    if Repeatable(GetQuestID and GetQuestID()) then return false end
    if action == "accept" then return p.accept and not (QuestFlagsPVP and QuestFlagsPVP()) and not BlockedShare() end
    return p.turnIn and (GetQuestMoneyToGet() or 0) == 0
end

local function SpecialGossip()
    for _, option in ipairs(C_GossipInfo.GetOptions() or {}) do
        local name = option.name
        if not IsSecret(name) and name and (name:find("|c", 1, true) or name:find("|C", 1, true) or name:find("<", 1, true)) then return true end
    end
end

-- Service icons (Interface\GossipFrame): banker, battlemaster, guild charters, tabards, flight master, trainer, vendor.
Q.serviceIcons = { [132050] = true, [132051] = true, [132055] = true, [132056] = true, [132057] = true, [132058] = true, [132060] = true }
Q.serviceNames = { Banker = true, BattleMaster = true, Petition = true, Tabard = true, Taxi = true, Trainer = true, Vendor = true }

function Q:IsService(option)
    local icon = option.overrideIconID or option.icon
    if type(icon) == "number" then return self.serviceIcons[icon] == true end
    if type(icon) == "string" then
        local kind = icon:match("GossipFrame[\\/](%a+)GossipIcon")
        return kind ~= nil and self.serviceNames[kind] == true
    end
    return false
end

Listen(Q, { "QUEST_DETAIL", "QUEST_ACCEPT_CONFIRM", "QUEST_PROGRESS", "QUEST_COMPLETE", "QUEST_GREETING", "GOSSIP_SHOW" }, function(self, event, ...)
    if IsShiftKeyDown() then return end
    local p = self.db.profile
    if event == "QUEST_DETAIL" then
        if not self:Eligible("accept") then return end
        if QuestGetAutoAccept and QuestGetAutoAccept() then CloseQuest() else AcceptQuest() end
    elseif event == "QUEST_ACCEPT_CONFIRM" then
        local starter, _, questID = ...
        if p.accept and not Repeatable(questID) and not (SharesBlocked() and not ns.IsTrusted(starter))
            and not QuestLogFull() and not UnitIsDeadOrGhost("player") then
            ConfirmAcceptQuest(); StaticPopup_Hide("QUEST_ACCEPT")
        end
    elseif event == "QUEST_PROGRESS" then
        if IsQuestCompletable() and self:Eligible("turnIn") then CompleteQuest() end
    elseif event == "QUEST_COMPLETE" then
        local choices = GetNumQuestChoices() or 0
        if choices <= 1 and self:Eligible("turnIn") then GetQuestReward(choices) end
    elseif event == "QUEST_GREETING" then
        if p.turnIn then
            for i = 1, GetNumActiveQuests() do
                local _, complete = GetActiveTitle(i)
                if complete and not Repeatable(GetActiveQuestID and GetActiveQuestID(i)) then return SelectActiveQuest(i) end
            end
        end
        if p.accept then
            for i = 1, GetNumAvailableQuests() do
                local _, _, repeatable = GetAvailableQuestInfo(i)
                if not repeatable then return SelectAvailableQuest(i) end
            end
        end
    elseif event == "GOSSIP_SHOW" then
        if not SpecialGossip() then
            if p.turnIn then
                for _, quest in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
                    if quest.isComplete and not quest.repeatable and quest.questID then return C_GossipInfo.SelectActiveQuest(quest.questID) end
                end
            end
            if p.accept then
                for _, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
                    if not quest.repeatable and quest.questID then return C_GossipInfo.SelectAvailableQuest(quest.questID) end
                end
            end
        end
        if p.skipGossip then
            local options = C_GossipInfo.GetOptions() or {}
            if #options == 1 and C_GossipInfo.GetNumAvailableQuests() == 0 and C_GossipInfo.GetNumActiveQuests() == 0 then
                local option = options[1]
                local forced = C_GossipInfo.ForceGossip()
                if not (option.selectOptionWhenOnlyOption and not forced) and option.gossipOptionID and self:IsService(option) then
                    C_GossipInfo.SelectOption(option.gossipOptionID)
                end
            end
        end
    end
end)

-- Skip NPC Chat, folded in.
ns.Retire("AutoGossip", {
    into = "AutoQuests", enabledByDefault = false,
    adopt = function(_, write, wasOn, _, hostWasOn)
        if wasOn then
            write.skipGossip = true
            if not hostWasOn then write.accept, write.turnIn = false, false end
        elseif hostWasOn then
            write.skipGossip = false
        end
    end,
})

---------------------------------------------------------------------------
-- Auto-Accept (Summons + Resurrection)
---------------------------------------------------------------------------
local S = HST:NewFeature("AutoAccept", {
    name = "Auto-Accept", category = "social", order = 4, enabledByDefault = false, command = "accept",
    summary = "Accepts summons and resurrections from other players.",
    examples = { "summons", "delay", "resurrect", "notInCombat" },
    description = "Accepts summons from warlocks and meeting stones after a short countdown (once out of combat) "
        .. "and accepts resurrections as soon as the game allows. Hold Shift to answer yourself.",
    pagePreview = false,
})
ns.AutoAccept = S

function S.info.preview(frame)
    local W = ns.Widgets
    if not frame.hstPopup then
        frame.hstPopup = W.Popup(frame, { icon = "Interface\\Icons\\Spell_Shadow_Twilight",
            text = "Zaltor wants to summon you to Stormwind.", buttons = { "Accept", "Decline" }, pick = 1, accept = true })
    end
    Countdown(frame, frame.hstPopup, S.db.profile.delay)
    W.Column(frame, { frame.hstPopup })
end

ns.Configure(S, {
    summons = true, delay = 5, anyone = true, friends = false, guild = false, communities = false,
    resurrect = true, notInCombat = true,
}, function(m)
    local function apply() m:Apply() end
    local _, option = ns.OptionsFor(m, apply)
    local function noSummons() return not m.db.profile.summons end
    local function chosen() return noSummons() or m.db.profile.anyone end
    local function noRes() return not m.db.profile.resurrect end
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            summons = ns.Section("Summons", 1, {
                summons = option("toggle", "summons", "Accept Summons", 1,
                    { desc = "Accepts summons from warlocks and meeting stones after a short countdown." }),
                delay = option("range", "delay", "Countdown (seconds)", 2, { min = 0, max = 30, step = 1,
                    desc = "Decline or hold Shift to stay.", disabled = noSummons }),
                anyone = option("toggle", "anyone", "Accept Any Summon", 3, { disabled = noSummons,
                    desc = "Accept summons from anyone. Turn off to accept only from the people chosen below." }),
                friends = option("toggle", "friends", "Friends", 4,
                    { desc = "Including Battle.net friends.", disabled = chosen }),
                guild = option("toggle", "guild", "Guild Members", 5, { disabled = chosen }),
                communities = option("toggle", "communities", "Community Members", 6, { disabled = chosen }),
            }),
            resurrect = ns.Section("Resurrection", 2, {
                resurrect = option("toggle", "resurrect", "Accept Resurrection", 1,
                    { desc = "Accepts resurrections from other players as soon as the game allows. Hold Shift to answer yourself." }),
                notInCombat = option("toggle", "notInCombat", "Skip While They Fight", 2, { disabled = noRes,
                    desc = "A resurrection from someone still fighting is left for you to accept. The game only shows combat for group members." }),
            }),
        } },
    } }
end, "Apply")

function S:AcceptsSummon(who)
    local info = C_SummonInfo
    if info.IsSummonSkippingStartExperience and info.IsSummonSkippingStartExperience() then return false end
    if info.GetSummonReason and Enum.SummonReason and info.GetSummonReason() == Enum.SummonReason.Scenario then return false end
    local p = self.db.profile
    return p.anyone or ns.IsFrom(who, nil, p.friends, p.guild, p.communities)
end

function S:Countdown(summon)
    if UnitAffectingCombat("player") then return self.events:RegisterEvent("PLAYER_REGEN_ENABLED") end
    local who, where = C_SummonInfo.GetSummonConfirmSummoner(), C_SummonInfo.GetSummonConfirmAreaName()
    if not self:AcceptsSummon(who) then return end
    local delay = self.db.profile.delay
    if delay > 0 then
        HST:Print(string.format("Accepting the summon from %s to %s in %d seconds. Decline it or hold Shift to stay.", who or "someone", where or "somewhere", delay))
    end
    C_Timer.After(delay, function() self:ConfirmSummon(summon, who, where) end)
end

S.RETRY = 0.5
function S:ConfirmSummon(summon, who, where)
    if summon ~= self.summons or not (self:IsEnabled() and self.db.profile.summons) or IsShiftKeyDown() then return end
    if UnitAffectingCombat("player") then return self.events:RegisterEvent("PLAYER_REGEN_ENABLED") end
    if (C_SummonInfo.GetSummonConfirmTimeLeft() or 0) <= 0 or C_SummonInfo.GetSummonConfirmSummoner() ~= who
        or C_SummonInfo.GetSummonConfirmAreaName() ~= where or not self:AcceptsSummon(who) then return end
    if PlayerCanTeleport and not PlayerCanTeleport() then
        return C_Timer.After(self.RETRY, function() self:ConfirmSummon(summon, who, where) end)
    end
    C_SummonInfo.ConfirmSummon()
    if HideSummonConfirmationDialogs then HideSummonConfirmationDialogs() else StaticPopup_Hide("CONFIRM_SUMMON") end
end

local function ResurrectionOffered()
    if not ResurrectGetOfferer then return false end
    local offerer = ResurrectGetOfferer()
    return IsSecret(offerer) or (offerer ~= nil and offerer ~= "")
end

S.MARGIN = 0.2
function S:AcceptResurrect(request, name)
    if request ~= self.request or not (self:IsEnabled() and self.db.profile.resurrect) or IsShiftKeyDown() then return end
    if self.db.profile.notInCombat and name and UnitAffectingCombat(name) then return end
    if ResurrectGetOfferer and not ResurrectionOffered() then return end
    local wait = GetCorpseRecoveryDelay()
    if wait > 0 then return C_Timer.After(wait + self.MARGIN, function() self:AcceptResurrect(request, name) end) end
    AcceptResurrect()
    for _, popup in ipairs({ "RESURRECT", "RESURRECT_NO_SICKNESS", "RESURRECT_NO_TIMER" }) do StaticPopup_Hide(popup) end
end

local function OnAcceptEvent(_, event, name)
    if event == "PLAYER_REGEN_ENABLED" then
        S.events:UnregisterEvent("PLAYER_REGEN_ENABLED")
        if S.db.profile.summons and (C_SummonInfo.GetSummonConfirmTimeLeft() or 0) > 0 then S:Countdown(S.summons) end
    elseif event == "CONFIRM_SUMMON" or event == "CANCEL_SUMMON" then
        S.events:UnregisterEvent("PLAYER_REGEN_ENABLED")
        S.summons = (S.summons or 0) + 1
        if event == "CONFIRM_SUMMON" and S.db.profile.summons then S:Countdown(S.summons) end
    elseif event == "RESURRECT_REQUEST" then
        S.request = (S.request or 0) + 1
        if S.db.profile.resurrect and not C_GameRules.IsHardcoreActive() then S:AcceptResurrect(S.request, name) end
    end
end

function S:Apply()
    if not (self.events or self:IsEnabled()) then return end
    local f = self.events
    if f then
        f:UnregisterAllEvents()
    else
        f = CreateFrame("Frame")
        self.events = f
        f:SetScript("OnEvent", OnAcceptEvent)
    end
    local on, p = self:IsEnabled(), self.db.profile
    if not (on and p.summons) then self.summons = (self.summons or 0) + 1 end
    if not (on and p.resurrect) then self.request = (self.request or 0) + 1 end
    if not on then return end
    if p.summons then
        pcall(f.RegisterEvent, f, "CONFIRM_SUMMON")
        pcall(f.RegisterEvent, f, "CANCEL_SUMMON")
    end
    if p.resurrect then pcall(f.RegisterEvent, f, "RESURRECT_REQUEST") end
end

function S:OnEnable() self:Apply() end
function S:OnDisable() self:Apply() end

-- Retire AutoSummon and AutoResurrect into AutoAccept.
ns.Retire("AutoSummon", {
    into = "AutoAccept", enabledByDefault = false,
    defaults = { delay = 5, anyone = true, friends = false, guild = false, communities = false },
    adopt = function(read, write, wasOn, _, hostWasOn)
        if not wasOn then return end
        write.summons = true
        if not hostWasOn then write.resurrect = false end
        for _, k in ipairs({ "delay", "anyone", "friends", "guild", "communities" }) do
            local v = read(k)
            if v ~= S.defaults.profile[k] then write[k] = v end
        end
    end,
})
ns.Retire("AutoResurrect", {
    into = "AutoAccept", enabledByDefault = false,
    defaults = { notInCombat = true },
    adopt = function(read, write, wasOn, _, hostWasOn)
        if not wasOn then return end
        write.resurrect = true
        if not hostWasOn then write.summons = false end
        if not read("notInCombat") then write.notInCombat = false end
    end,
})

---------------------------------------------------------------------------
-- Selling at vendors, shared by Sell Junk and Sell Clutter: one sale per vendor visit sells what every selling module
-- that's on picks, one item per step. A vendor accepts a burst but may drop sales that arrive too quickly, so two
-- modules each selling at that pace would be too fast together.
--
-- A seller answers SalePrice(info, bag, slot) with the price of one of the slot's items when it would sell them (and
-- optionally why), else nil; the first seller (in the order added) that would sell an item gets it, and each seller's
-- items are sold after those of the sellers before it. Its Sold(sales) hears what went through ({ bag, slot, itemID,
-- total, count, link, reason }). Optional: PrepareSale(), run once before a scan, for work every slot shares: it
-- answers whether the seller is ready (false waits a little for data still loading) and a context, which the scan
-- hands SalePrice as a fourth argument; Keeps(itemID), true for items no seller may sell; Limit(), the most items it
-- sells in one visit. A SalePrice that keeps an item because its data is still loading sets saleWaiting, which waits
-- the same way. KEPT, the words for what the seller kept for the auction house (see Sale:WorthMoreAtAuction): a
-- format taking the count, "item" or "items", what they're worth there, and their names.
---------------------------------------------------------------------------
local Sale = { sellers = {}, step = 0.1 }
ns.VendorSale = Sale

-- The last bag ID to look in: your bags, and Forever's reagent bag.
function Sale.LastBag() return NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 end

-- Whether you've told the game not to sell junk from this bag (its bag menu's "Ignore for Sell All Junk"), which
-- every selling module honors.
function Sale.Excluded(bag)
    if bag == 0 then return C_Container.GetBackpackSellJunkDisabled ~= nil and C_Container.GetBackpackSellJunkDisabled() == true end
    local flag = Enum and Enum.BagSlotFlags and Enum.BagSlotFlags.ExcludeJunkSell
    return flag ~= nil and C_Container.GetBagSlotFlag ~= nil and C_Container.GetBagSlotFlag(bag, flag) == true
end

-- Every selling module listens for the vendor opening; the first of them that's on starts the sale.
function Sale:Leads(seller)
    for _, other in ipairs(self.sellers) do
        if other:IsEnabled() then return other == seller or other.host == seller end
    end
    return false
end

-- Whether a selling module keeps this item from every seller (a Never sell list holds whether its module is on or not),
-- or Restock at Vendors would buy it back (see R:Keeps).
function Sale:Kept(itemID)
    for _, seller in ipairs(self.sellers) do
        if seller.Keeps and seller:Keeps(itemID) then return true end
    end
    local restock = ns.Restock
    return restock ~= nil and restock:Keeps(itemID)
end

-- Shared item-instance protections. Scans check bag exclusion once per bag; actions check it again below.
function Sale:SlotAllowed(info, bag, slot)
    if not (info and info.itemID) or info.isLocked or info.hasNoValue or self:Kept(info.itemID) then return false end
    local quest = C_Container.GetContainerItemQuestInfo(bag, slot)
    return not (quest and (quest.isQuestItem or quest.questID))
end

-- Recheck current protections at the action boundary and for a specific bag-item tooltip.
function Sale:Price(seller, info, bag, slot)
    if not seller:IsEnabled() or self.Excluded(bag) or not self:SlotAllowed(info, bag, slot) then return nil end
    return seller:SalePrice(info, bag, slot)
end

-- Keeping what's worth more at auction (a seller's "auction" setting): whether `count` of an item (a link or an item
-- ID) would earn at least the seller's chosen amount more at the auction house, after its cut, than the vendor's
-- `price` each. Super Auction House answers with its saved price, or nil while it's off or has none: nothing is kept
-- then. A scan counts a slot for the first seller that keeps it this way, unless a later one sells it (see Sale:Find),
-- and the vendor visit says it in the seller's KEPT words.
local AUCTION_CUT = 0.95
function Sale:WorthMoreAtAuction(seller, item, count, price)
    local p = seller.db.profile
    if not p.auction then return false end
    local value = ns.AuctionValue and ns.AuctionValue(item)
    if not value or (value * AUCTION_CUT - price) * count < p.auctionGain * 100 then return false end
    if not self.keeper then self.keeper, self.keeperWorth = seller, value * count end
    return true
end

-- A scan found a stack its seller keeps for the auction house: counted and, for a seller that says what it sold,
-- named while the line has room.
Sale.KEPT_NAMED = 6
function Sale:Keep(seller, info)
    seller.keptCount, seller.keptWorth = seller.keptCount + 1, seller.keptWorth + self.keeperWorth
    if not seller.db.profile.summary then return end
    local names = seller.keptNames
    if not names then
        names = {}
        seller.keptNames = names
    end
    if #names < self.KEPT_NAMED then
        local count = info.stackCount or 1
        names[#names + 1] = (info.hyperlink or ("item:" .. info.itemID)) .. (count > 1 and "x" .. count or "")
    end
end

-- Says what each seller's scan kept for the auction house: "Kept 2 items worth 23s 80c at auction: [Peacebloom]x20
-- [Copper Ore]x12." Once, until a scan keeps something else.
function Sale:TellKept()
    for _, seller in ipairs(self.sellers) do
        if seller.KEPT and seller:IsEnabled() and seller.db.profile.summary then
            local count, line = seller.keptCount, nil
            if count > 0 then
                local names = seller.keptNames
                line = string.format(seller.KEPT, count, count == 1 and "item" or "items", Money(seller.keptWorth),
                    table.concat(names, " ")) .. (count > #names and " and " .. (count - #names) .. " more." or ".")
            end
            if line ~= seller.toldKept then
                seller.toldKept = line
                if line then HST:Print(line) end
            end
        end
    end
end

-- The two settings a seller offers for it, greyed out while Super Auction House is off.
function Sale.AuctionOptions(profile, order)
    local off = ns.AuctionPricesOff
    return ns.Option(profile, "toggle", "auction", "Keep AH-Valuable", order,
            { desc = "Keeps items worth more at auction than to a vendor. Needs Super Auction House on.", disabled = off }),
        ns.Option(profile, "range", "auctionGain", "Min AH Gain (silver)", order + 1, { min = 1, max = 500, step = 1,
            desc = "Minimum extra value over vendor price (in silver) to keep an item for auction.",
            disabled = function() return off() or not profile().auction end })
end

-- Bag slots holding something a selling module that's on would sell: { bag, slot, itemID, seller }, each seller's in
-- bag order after those of the sellers before it.
function Sale:Find()
    local active, found, contexts, list, waiting = {}, {}, {}, {}, false
    for _, seller in ipairs(self.sellers) do
        if seller:IsEnabled() then
            active[#active + 1] = seller
            found[seller] = {}
            seller.keptCount, seller.keptWorth = 0, 0
            if seller.keptNames then wipe(seller.keptNames) end
            if seller.PrepareSale then
                local ready, context = seller:PrepareSale()
                contexts[seller] = context
                if ready == false then waiting = true end
            end
        end
    end
    for bag = 0, #active > 0 and self.LastBag() or -1 do
        for slot = 1, self.Excluded(bag) and 0 or C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if self:SlotAllowed(info, bag, slot) then
                self.keeper = nil
                for _, seller in ipairs(active) do
                    if seller:SalePrice(info, bag, slot, contexts[seller]) then
                        local mine = found[seller]
                        mine[#mine + 1] = { bag = bag, slot = slot, itemID = info.itemID, seller = seller }
                        self.keeper = nil -- a seller before this one kept it for the auction house; this one sells it
                        break
                    end
                end
                if self.keeper then self:Keep(self.keeper, info) end
            end
        end
    end
    -- A seller that reads its facts for the first item that needs them (Sell Junk) only then learns they're loading.
    for _, seller in ipairs(active) do
        if seller.saleWaiting then waiting, seller.saleWaiting = true, nil end
    end
    local eligible = {}
    for _, seller in ipairs(active) do
        eligible[seller] = #found[seller]
        local limit = seller.Limit and seller:Limit()
        for i, item in ipairs(found[seller]) do
            if limit and i > limit then break end
            list[#list + 1] = item
        end
    end
    return list, waiting, eligible
end

-- True while you're talking to a vendor. Selling uses the item, which anywhere else would equip or consume it.
local function AtMerchant()
    return C_PlayerInteractionManager.IsInteractingWithNpcOfType(Enum.PlayerInteractionType.Merchant) == true
end

-- Sells one item per step. Each vendor visit has its own number: closing the vendor, a new visit or turning the last
-- selling module off ends the steps of the old one, and so does combat, where selling is blocked. A sale the vendor
-- dropped (its item still there and no longer locked once the rest are done) is tried once more.
function Sale:Open()
    self.visit = (self.visit or 0) + 1
    local visit, list, queue, index, retried = self.visit, nil, nil, 0, false
    local function step(checked)
        index = index + 1
        if not queue[index] and not retried and visit == self.visit then
            retried = true
            for _, item in ipairs(list) do
                local info = item.total and C_Container.GetContainerItemInfo(item.bag, item.slot)
                if info and info.itemID == item.itemID and not info.isLocked then
                    item.total = nil
                    queue[#queue + 1] = item
                end
            end
        end
        local item = queue[index]
        -- The first step comes right after the scan, which checked the vendor and combat.
        if visit ~= self.visit or not item or not checked and (not AtMerchant() or InCombatLockdown()) then
            return self:Confirm(list)
        end
        -- Checked again for each item: bags may have been sorted, and the settings changed, since the scan.
        local seller, info = item.seller, C_Container.GetContainerItemInfo(item.bag, item.slot)
        local price, reason
        if info and info.itemID == item.itemID then
            price, reason = self:Price(seller, info, item.bag, item.slot)
        end
        if price then
            C_Container.UseContainerItem(item.bag, item.slot)
            item.total, item.count, item.link, item.reason = price * (info.stackCount or 1), info.stackCount or 1, info.hyperlink, reason
        end
        C_Timer.After(self.step, step)
    end
    -- Scan after the vendor opens. Cold protection data gets a bounded chance to arrive; unknown items stay kept.
    local attempts = 0
    local function begin()
        if visit ~= self.visit or not AtMerchant() or InCombatLockdown() then return end
        local waiting
        list, waiting = self:Find()
        attempts = attempts + 1
        if waiting and attempts < 6 then return C_Timer.After(0.5, begin) end
        if waiting then HST:Print("Kept some items while your quest data loads. Visit the vendor again to sell them.") end
        self:TellKept()
        if #list == 0 then return end
        queue = { unpack(list) }
        step(true)
    end
    C_Timer.After(self.step, begin)
end

-- The vendor closed.
function Sale:Close() self.visit, self.told = (self.visit or 0) + 1, nil end

-- What a sale says when quests under a collapsed header keep items back. Sell Junk and Sell Clutter both hold back for
-- it and share this text, so TellOnce says it once a visit rather than once for each.
Sale.HIDDEN = "Junk and clutter are kept while quests are under collapsed headers in your quest log, since what they "
    .. "need can't be read. Expand the headers to sell them."

-- Prints a notice once per vendor visit, however many scans (the sale's, a repair short of gold) come to it.
function Sale:TellOnce(text)
    self.told = self.told or {}
    if self.told[text] then return end
    self.told[text] = true
    HST:Print(text)
end

-- A selling module was turned off. With none left on the sale stops, since MERCHANT_CLOSED no longer arrives; otherwise
-- that module's items are skipped when their turn comes.
function Sale:Left()
    for _, seller in ipairs(self.sellers) do
        if seller:IsEnabled() then return end
    end
    self:Close()
end

-- Tells each seller that's still on what it sold: a sale counts once its slot no longer holds the item, so one the
-- vendor refused isn't counted. Sales still in progress (their items locked) are waited for, a little.
function Sale:Confirm(list, checks)
    local tried, pending = false, false
    for _, item in ipairs(list) do
        if item.total then
            tried = true
            local info = not item.sold and C_Container.GetContainerItemInfo(item.bag, item.slot)
            if item.sold or not info or info.itemID ~= item.itemID then item.sold = true
            elseif info.isLocked then pending = true end
        end
    end
    if not tried then return end
    checks = (checks or 0) + 1
    if pending and checks <= 10 then return C_Timer.After(0.2, function() self:Confirm(list, checks) end) end
    for _, seller in ipairs(self.sellers) do
        if seller:IsEnabled() then
            local sold = {}
            for _, item in ipairs(list) do
                if item.sold and item.seller == seller then sold[#sold + 1] = item end
            end
            if #sold > 0 then seller:Sold(sold) end
        end
    end
end

-- Registers a seller with VendorSale without its own event frame (used for Sell Junk inside Auto-Sell so greys sell
-- before clutter in one visit).
function Sale:AddSeller(seller)
    self.sellers[#self.sellers + 1] = seller
end

-- Listens for vendor visits on behalf of a selling host module: opens the sale when any of its sellers is on; Shift skips.
function Sale:Listen(seller)
    self.sellers[#self.sellers + 1] = seller
    Listen(seller, { "MERCHANT_SHOW", "MERCHANT_CLOSED" }, function(module, event)
        if event == "MERCHANT_CLOSED" then self:Close()
        elseif event == "MERCHANT_SHOW" then
            if module.InvalidateProtection then module:InvalidateProtection() end
            if not IsShiftKeyDown() and self:Leads(module) then self:Open() end
        end
    end)
    function seller:OnUnlisten() Sale:Left() end
end

---------------------------------------------------------------------------
-- Repair Automatically
---------------------------------------------------------------------------
local A = HST:NewFeature("AutoRepair", {
    name = "Repair Automatically", category = "loot", order = 6, enabledByDefault = false,
    summary = "Repairs your gear at vendors.", examples = { "guildFunds", "summary" },
    description = "Repairs your gear whenever you visit a vendor who can repair. Hold Shift to skip.",
})
ns.AutoRepair = A
Settings(A, { guildFunds = false, summary = true }, function(m) return {
    guildFunds = Toggle(m, "guildFunds", "Use Guild Funds", 1,
        "Pays from the guild bank when your rank allows it, and from your gold for the rest."),
    summary = Toggle(m, "summary", "Chat Summary", 2, "Prints a chat summary of the repair cost."),
} end)

A.info.pagePreview = false -- its preview shows in the tweak list, not on its settings page

-- Settings preview: worn gear mended to full durability, then the chat summary. Gear: icon, durability.
local WORN = { { "INV_Helmet_03", 0.4 }, { "INV_Chest_Chain_05", 0.15 }, { "INV_Boots_05", 0.65 }, { "INV_Axe_04", 0 } }
local function DurabilityColor(value)
    if value >= 1 then return 0.2, 0.8, 0.2 elseif value >= 0.5 then return 0.95, 0.8, 0.1 elseif value > 0.2 then return 1, 0.5, 0.1 end
    return 0.9, 0.1, 0.1
end
function A.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstGear
    if not v then
        v = { slots = {} }
        frame.hstGear = v
        local panel = W.Panel(frame, 150, 50)
        v.panel = panel
        for i, item in ipairs(WORN) do
            local slot = W.Slot(panel, "Interface\\Icons\\" .. item[1], 26)
            slot:SetPoint("TOPLEFT", 11 + (i - 1) * 34, -8)
            local track = W.Fill(panel, { 0, 0, 0, 1 }, "ARTWORK")
            track:SetSize(26, 4)
            track:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -4)
            slot.bar = W.Fill(panel, { 1, 1, 1, 1 }, "ARTWORK", 1)
            slot.bar:SetHeight(4)
            slot.bar:SetPoint("LEFT", track, "LEFT")
            v.slots[i] = slot
        end
        v.line = W.ChatLine(frame, "")
    end
    -- Written each time, in the money style of the moment, and laid out by its height.
    v.line:SetText(W.Chat("Repaired for " .. Money(14250) .. "."))
    W.Column(frame, { v.panel, 10, v.line })
    local summary = A.db.profile.summary
    local shownMended
    W.Loop(frame, 5, function(t)
        local mended = math.max(0, math.min(1, (t - 1) / 0.6))
        if mended == shownMended then return end
        shownMended = mended
        for i, slot in ipairs(v.slots) do
            local value = WORN[i][2] + (1 - WORN[i][2]) * mended
            slot.bar:SetWidth(26 * value)
            slot.bar:SetShown(value > 0)
            slot.bar:SetColorTexture(DurabilityColor(value))
            -- Broken gear shows red.
            if value > 0 then slot.icon:SetVertexColor(1, 1, 1) else slot.icon:SetVertexColor(1, 0.25, 0.25) end
        end
        v.line:SetShown(summary and mended >= 1)
    end)
end

-- What the guild bank can pay toward a repair, read the way the vendor's guild repair tooltip does (-1 is no limit
-- on withdrawals). The bank's balance reads 0 until the guild bank has been opened this session, so 0 means unknown.
local function GuildRepairFunds()
    if not (GetGuildBankWithdrawMoney and GetGuildBankMoney) then return 0 end
    local allowed, bank = GetGuildBankWithdrawMoney(), GetGuildBankMoney()
    if type(allowed) ~= "number" or type(bank) ~= "number" then return 0 end
    return allowed == -1 and bank or math.min(allowed, bank)
end

-- A repair is reported once the game shows it happened (nothing left to repair), not when it's asked for. With guild
-- funds the game pays what your guild allows and takes the rest from your gold, so the guild is only named as paying
-- for what the vendor's own tooltip would say it covers.
function A:Repair(cost, guild)
    local source, funds = "", guild and GuildRepairFunds() or 0
    if guild and funds >= cost then
        source = " from guild funds"
    elseif guild and funds > 0 then
        source = " (" .. Money(funds) .. " from guild funds, the rest from your gold)"
    elseif guild then
        source = ", with guild funds as far as your guild allows"
    end
    local repair = { cost = cost, source = source }
    self.repair = repair
    RepairAllItems(guild and true or nil)
    -- The durability update confirms it; without one, look again, and give up only after allowing for a slow server.
    C_Timer.After(1, function() self:CheckRepair(repair) end)
    C_Timer.After(self.CONFIRM, function() self:CheckRepair(repair, true) end)
end
A.CONFIRM = 4

function A:CheckRepair(repair, last)
    if self.repair ~= repair or not self:IsEnabled() then return end
    if not CanMerchantRepair() then self.repair = nil; return end -- the vendor closed: nothing to read
    local left, needed = GetRepairAllCost()
    if needed and (left or 0) > 0 then
        if not last then return end
        self.repair = nil
        local short = GetMoney() < left
        -- Gold arriving while you're still at the vendor (junk selling) tries again.
        self.waiting = short and "failed" or nil
        return HST:Print("The repair didn't go through; " .. Money(left) .. " is still needed." .. (short and " You don't have enough gold." or ""))
    end
    self.repair = nil
    if self.db.profile.summary then HST:Print("Repaired for " .. Money(repair.cost) .. repair.source .. ".") end
end

-- Repairs at the open vendor when it can and there's something to repair. Without enough gold it waits for more to
-- arrive while you're there (Sell Junk or Sell Clutter selling): it says so now when nothing is being sold, else only if you
-- leave still short.
function A:TryRepair()
    if self.repair or not CanMerchantRepair() then return end
    local cost, needed = GetRepairAllCost()
    if not needed or (cost or 0) <= 0 then self.waiting = nil; return end
    local guild = self.db.profile.guildFunds and IsInGuild() and CanGuildBankRepair and CanGuildBankRepair()
    -- With guild funds the game splits the bill itself (and CheckRepair reports a repair that didn't happen); what
    -- the guild can pay isn't reliably known here, so only a repair from your own gold is checked first.
    if not guild and GetMoney() < cost then
        if self.waiting then return end
        local selling = #ns.VendorSale:Find() > 0
        self.waiting = selling and cost or "told"
        if not selling then HST:Print("Not enough gold to repair (" .. Money(cost) .. ").") end
        return
    end
    self.waiting = nil
    self:Repair(cost, guild and true or false)
end

-- Durability and money changes only matter at a vendor, so they're listened to only while one is open: away from one
-- they arrive with every fight and every coin looted.
local VENDOR_EVENTS = { "UPDATE_INVENTORY_DURABILITY", "PLAYER_MONEY" }
function A:WatchVendor(open)
    for _, event in ipairs(VENDOR_EVENTS) do
        if open then self.events:RegisterEvent(event) else self.events:UnregisterEvent(event) end
    end
end

Listen(A, { "MERCHANT_SHOW", "MERCHANT_CLOSED" }, function(self, event)
    if event == "UPDATE_INVENTORY_DURABILITY" then
        if self.repair then self:CheckRepair(self.repair) end
    elseif event == "PLAYER_MONEY" then
        if self.waiting then self:TryRepair() end
    elseif event == "MERCHANT_CLOSED" then
        self:WatchVendor(false)
        if type(self.waiting) == "number" then HST:Print("Not enough gold to repair (" .. Money(self.waiting) .. ").") end
        self.repair, self.waiting = nil, nil
    else
        -- A vendor who can't repair has nothing to wait for.
        self:WatchVendor(CanMerchantRepair() and true or false)
        if IsShiftKeyDown() then return end
        self.waiting = nil
        self:TryRepair()
    end
end)
function A:OnUnlisten() self.repair, self.waiting = nil, nil end
