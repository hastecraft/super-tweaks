-- Quest Reward Value: when a quest offers a choice of rewards, the one a vendor pays the most for gets a gold coin and
-- its price, so the best one to sell is easy to spot. A reward that sells for more than that at auction, by Super
-- Auction House's saved prices, gets a coin and that price too. Nothing is chosen for you.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local Money = ns.Money

local Q = HST:NewFeature("QuestRewards", {
    name = "Quest Reward Value", category = "quests", order = 5,
    summary = "Marks the quest reward that sells for the most.",
    description = "When a quest lets you choose a reward, the one that sells to a vendor for the most gets a gold coin "
        .. "and its price.",
})
ns.QuestRewards = Q
ns.Configure(Q, { auction = false }, function(m)
    local _, option = ns.OptionsFor(m, function() if m:IsEnabled() then m:Update() end end)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "Settings", order = 1, args = {
            auction = option("toggle", "auction", "Use Auction Value", 1,
                { desc = "Also marks a reward that sells for more at auction than to a vendor. Needs Super Auction House on.",
                  disabled = ns.AuctionPricesOff }),
        } },
    } }
end)

local ItemInfo = C_Item.GetItemInfo
local COIN = "Interface\\MoneyFrame\\UI-GoldIcon"
local AH_CUT = 0.95

-- Settings preview: three rewards to choose from, the most valuable marked with a coin and its price.
local CHOICES = { { "INV_Chest_Leather_09", "Tunic" }, { "INV_Sword_04", "Blade" }, { "INV_Jewelry_Ring_03", "Ring" } }
function Q.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstRewards
    if not v then
        v = {}
        frame.hstRewards = v
        local row = CreateFrame("Frame", nil, frame)
        row:SetSize(3 * 50 - 10, 56)
        for i, choice in ipairs(CHOICES) do
            local slot = W.Slot(row, "Interface\\Icons\\" .. choice[1], 40)
            slot:SetPoint("TOPLEFT", (i - 1) * 50, 0)
            if i == 2 then
                v.coin = W.Icon(slot, COIN, 14, "OVERLAY")
                v.coin:SetPoint("CENTER", slot, "TOPLEFT", 2, -2)
                v.price = W.Text(row, "GameFontNormalSmall", nil, "CENTER")
                v.price:SetPoint("TOP", slot, "BOTTOM", 0, -3)
            end
        end
        W.Column(frame, { row })
    end
    -- Written each time, in the money style of the moment.
    v.price:SetText(Money(12575, 10))
    W.Loop(frame, 3, function(t) v.coin:SetAlpha(0.6 + 0.4 * math.abs(math.cos(t * math.pi))) end, 1)
end

---------------------------------------------------------------------------
-- Each reward button gets a mark (a coin and a price), made the first time it's the best one. The game redraws the
-- rewards when the quest frame shows them and again as item details arrive; the marks follow.
---------------------------------------------------------------------------
local marks = {}

local function Mark(button)
    local mark = marks[button]
    if mark then return mark end
    mark = CreateFrame("Frame", nil, button)
    mark:SetAllPoints()
    mark:SetFrameLevel(button:GetFrameLevel() + 2)
    mark.coin = mark:CreateTexture(nil, "OVERLAY")
    mark.coin:SetSize(16, 16)
    mark.coin:SetTexture(COIN)
    mark.coin:SetPoint("CENTER", button.Icon or button, "TOPLEFT", 3, -3)
    mark.price = mark:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    mark.price:SetPoint("BOTTOMRIGHT", -4, 1)
    marks[button] = mark
    return mark
end

-- The marks on one rewards frame's buttons (the quest frame's and the quest log's are drawn apart), or on all.
local function HideMarks(rewards)
    for button, mark in pairs(marks) do
        if not rewards or button:GetParent() == rewards then mark:Hide() end
    end
end

-- The choices that sell for the most, as Best and BestInLog find them: at a vendor (the choice's index and price) and
-- at auction. waiting is true while an item's details haven't arrived yet.
local vendorAt, vendorValue, auctionAt, auctionValue, waiting

local function Reset() vendorAt, vendorValue, auctionAt, auctionValue, waiting = nil, 0, nil, 0, false end

-- Counts one choice. Its auction price is Super Auction House's lowest saved one after the 5% cut: there's none while
-- that tweak is off, and none for a reward that binds when picked up.
local function Consider(index, link, count)
    local name, _, _, _, _, _, _, _, _, _, vendor, _, _, bind = ItemInfo(link)
    if not name then waiting = true; return end
    count = math.max(1, count or 1)
    vendor = (vendor or 0) * count
    if vendor > vendorValue then vendorAt, vendorValue = index, vendor end
    if bind ~= 1 and bind ~= 4 then
        local price = Q.db.profile.auction and ns.AuctionValue(link)
        local auction = price and math.floor(price * AH_CUT) * count
        if auction and auction > auctionValue then auctionAt, auctionValue = index, auction end
    end
end

local function Best()
    Reset()
    for i = 1, GetNumQuestChoices() or 0 do
        local _, _, count = GetQuestItemInfo("choice", i)
        local link = GetQuestItemLink("choice", i)
        if link then Consider(i, link, count) end
    end
end

-- The same for the quest selected in the quest log, which reads its choices with calls of its own. Currencies are left
-- out: the game numbers the log's item choices apart from them, and so do the indexes here. Returns how many item
-- choices there are.
local function BestInLog()
    Reset()
    local questID = C_QuestLog.GetSelectedQuest()
    local items = 0
    for i = 1, questID and GetNumQuestLogChoices(questID, true) or 0 do
        if not GetQuestLogChoiceInfoLootType or GetQuestLogChoiceInfoLootType(i) == 0 then
            items = items + 1
            local link = GetQuestLogItemLink("choice", items)
            if link then
                local _, _, count = GetQuestLogChoiceInfo(i)
                Consider(items, link, count)
            end
        end
    end
    return items
end

function Q:Update()
    local frame = QuestInfoFrame
    -- The quest frame's rewards, or the quest log's (shown in a frame of their own).
    local rewards = frame and (frame.rewardsFrame or QuestInfoRewardsFrame)
    if not rewards then return end
    HideMarks(rewards)
    if not (self:IsEnabled() and rewards:IsShown()) then return end
    if frame.questLog then
        if not (C_QuestLog and C_QuestLog.GetSelectedQuest and GetNumQuestLogChoices and GetQuestLogChoiceInfo
            and GetQuestLogItemLink) then return end
        if BestInLog() < 2 then return end
    else
        if (GetNumQuestChoices() or 0) < 2 then return end
        Best()
    end
    -- Item details still loading: drawn again when they arrive.
    if waiting then self.events:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
    -- An auction price is marked when it beats every vendor price.
    if auctionValue <= vendorValue then auctionAt = nil end
    if not (vendorAt or auctionAt) then return end
    for _, button in ipairs(rewards.RewardButtons or {}) do
        if button:IsShown() and button.type == "choice" and button.objectType == "item" then
            local id = button:GetID()
            if id == auctionAt then
                local mark = Mark(button)
                mark.price:SetText("Auction " .. Money(auctionValue, 10))
                mark:Show()
            elseif id == vendorAt then
                local mark = Mark(button)
                mark.price:SetText(Money(vendorValue, 10))
                mark:Show()
            end
        end
    end
end

-- Hooks can't be removed; each checks the module state. The quest frame and the quest log draw their rewards through
-- QuestInfo_Display, and draw them again through QuestInfo_ShowRewards as item details arrive.
function Q:Hook()
    if self.hooked or not (QuestInfo_Display and QuestInfo_ShowRewards) then return end
    self.hooked = true
    local function update() if Q:IsEnabled() then Q:Update() end end
    hooksecurefunc("QuestInfo_Display", update)
    hooksecurefunc("QuestInfo_ShowRewards", update)
end

-- The quest frame closing ends the wait for item details.
ns.Listen(Q, { "QUEST_FINISHED" }, function(self, event)
    if event == "GET_ITEM_INFO_RECEIVED" then
        self.events:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
        -- Several items arrive at once: one redraw, a frame later.
        if not self.queued then
            self.queued = true
            C_Timer.After(0, function() self.queued = nil; if self:IsEnabled() then self:Update() end end)
        end
    else
        self.events:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
        HideMarks(QuestInfoRewardsFrame)
    end
end)
function Q:OnListen() self:Hook(); self:Update() end
function Q:OnUnlisten() HideMarks() end
