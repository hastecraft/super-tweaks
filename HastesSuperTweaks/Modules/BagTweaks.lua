-- Bags: the combined bags where and as big as you want them, the free-slot count on the backpack button counting
-- only slots any item can go in, the game's Clean Up and fill directions set again at every login, a Clean Up button
-- on the combined bags whenever the game's own isn't there, and optional auto-equipping of larger bags as they arrive.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST

local B = HST:NewFeature("BagTweaks", {
    name = "Bags", category = "gear", order = 4, command = "bags", enabledByDefault = false,
    summary = "Move and size combined bags, count usable slots, and auto-equip bigger bags.",
    examples = { "move", "scale", "freeSlots", "autoEquip", "sortRight" },
    description = "Lets you drag and size the combined bags, counts only usable free slots on the backpack button, "
        .. "adds a Clean Up button when missing, keeps your sort and fill directions, and optionally equips new bags "
        .. "that replace your smallest one.",
})
ns.BagTweaks = B

-- Clean Up and new items: GAME leaves the game's setting alone, ON and OFF set it at every login.
local DIRECTIONS = { GAME = "As the game has it", ON = "On", OFF = "Off" }
local DIRECTION_ORDER = { "GAME", "ON", "OFF" }

ns.Configure(B, {
    move = true, x = false, y = false, scale = 1, freeSlots = true, sortButton = true, sortRight = "GAME", insertLeft = "GAME",
    autoEquip = false, autoEquipBoe = false, autoEquipAnnounce = true,
}, function(m)
    local function apply() m:Apply() end
    local _, option = ns.OptionsFor(m, apply)
    -- Classic Era has no combined bags, Clean Up or fill directions: only the free-slot count and auto-equip apply there.
    local function noCombined() return not ContainerFrameCombinedBags end
    local function noSort() return not C_Container.SetSortBagsRightToLeft end
    local function noAutoEquip() return not m.db.profile.autoEquip end
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            window = ns.Section("Combined Bags", 1, {
                move = option("toggle", "move", "Drag to Move", 1,
                    { desc = "Drag the combined bags by their title or any empty spot; they open where you left them." }),
                scale = option("range", "scale", "Scale", 2, { min = 0.5, max = 1.5, step = 0.05, isPercent = true,
                    desc = "At 100% the game sizes them, shrinking them to fit a small screen." }),
                sortButton = option("toggle", "sortButton", "Show Clean Up Button", 3,
                    { desc = "Puts a Clean Up Bags button on the combined bags when the game doesn't show its own, as "
                        .. "with a gamepad. /hst sort cleans up your bags too." }),
                reset = { type = "execute", name = "Reset Position", order = 4, desc = "Puts the bags back where the game opens them.",
                    func = function() local p = m.db.profile; p.x, p.y = false, false; m:Apply() end },
                note = { type = "description", order = 5, name = "Turn on Use Combined Inventory Bags in the game's "
                    .. "options to use the combined bags." },
            }, { disabled = noCombined }),
            slots = ns.Section("Free Slots", 2, {
                freeSlots = option("toggle", "freeSlots", "Usable Slots Only", 1,
                    { desc = "The number on the backpack button leaves out quivers, ammo pouches, soul bags and "
                        .. "profession bags; pointing at it lists their free slots." }),
            }),
            autoEquip = ns.Section("Auto-Equip Bags", 3, {
                autoEquip = option("toggle", "autoEquip", "Auto-Equip Bigger Bags", 1,
                    { desc = "Puts new bags in an empty bag slot, or swaps out your smallest bag if the new one has "
                        .. "more slots and moves its contents over." }),
                autoEquipBoe = option("toggle", "autoEquipBoe", "Include BoE Bags", 2,
                    { desc = "Also equips bind-on-equip bags that aren't bound yet, after the game asks you to confirm.",
                      disabled = noAutoEquip }),
                autoEquipAnnounce = option("toggle", "autoEquipAnnounce", "New bags in chat", 3,
                    { disabled = noAutoEquip }),
            }),
            order = ns.Section("Sort & Fill Order", 4, {
                help = { type = "description", order = 0, name = "WoW Forever's options don't have these. They're set "
                    .. "again every time you log in." },
                sortRight = option("select", "sortRight", "Sort right to left", 1, { values = DIRECTIONS,
                    sorting = DIRECTION_ORDER, desc = "Clean Up fills your bags from the other end." }),
                insertLeft = option("select", "insertLeft", "Insert left to right", 2, { values = DIRECTIONS,
                    sorting = DIRECTION_ORDER, desc = "New items go into your leftmost bag before your backpack." }),
            }, { disabled = noSort }),
        } },
    } }
end, "Apply")

---------------------------------------------------------------------------
-- Settings preview: the combined bags, dragged into place, cleaned up, and the true free count.
---------------------------------------------------------------------------
B.info.pagePreview = false -- its preview shows in the tweak list, not on its settings page

local ITEMS = { "INV_Misc_Food_14", "INV_Fabric_Linen_01", "INV_Potion_51", "INV_Misc_Pelt_Wolf_Ruin_02", "INV_Ore_Copper_01" }
function B.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstBags
    if not v then
        v = { slots = {} }
        frame.hstBags = v
        v.bags = W.Panel(frame, 150, 78)
        local title = W.Text(v.bags, "GameFontNormalSmall")
        title:SetPoint("TOPLEFT", 8, -6)
        title:SetText("Combined Backpack")
        v.sort = W.Icon(v.bags, "Interface\\Icons\\INV_Pet_Broom", 14)
        v.sort:SetPoint("TOPRIGHT", -6, -4)
        for i = 1, 10 do
            local slot = W.Slot(v.bags, nil, 20)
            slot:SetPoint("TOPLEFT", 9 + (i - 1) % 5 * 27, -22 - math.floor((i - 1) / 5) * 26)
            slot.icon = slot:CreateTexture(nil, "ARTWORK")
            W.Inside(slot.icon, slot)
            slot.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
            v.slots[i] = slot.icon
        end
        W.Column(frame, { v.bags })
    end
    -- The items scattered, then cleaned up to the front.
    local scattered, shown = { 2, 5, 6, 8, 10 }, nil
    W.Loop(frame, 4, function(t)
        local tidy = t > 1.5
        if tidy ~= shown then
            shown = tidy
            for _, icon in ipairs(v.slots) do icon:SetTexture(nil) end
            for n, path in ipairs(ITEMS) do v.slots[tidy and n or scattered[n]]:SetTexture("Interface\\Icons\\" .. path) end
        end
        v.sort:SetAlpha(t > 1.2 and t < 1.5 and 0.4 or 1)
    end)
end

---------------------------------------------------------------------------
-- Moving the combined bags. The game places its bags every time they open (UpdateContainerFrameAnchors); a frame
-- moved here is placed again right after, from the corner it was left at (bottom right, as the game anchors it, so
-- bags added later grow away from it). The bag frames aren't protected, so this works in combat too.
---------------------------------------------------------------------------
local function Combined() return ContainerFrameCombinedBags end

function B:PlaceBags()
    local f = Combined()
    if not (f and self:IsEnabled() and f:IsShown()) then return end
    local p = self.db.profile
    if p.scale ~= 1 and f:GetScale() ~= p.scale then f:SetScale(p.scale) end
    if p.move and p.x then
        local scale = f:GetScale()
        f:ClearAllPoints()
        f:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", p.x / scale, p.y / scale)
    end
end

-- The bags were dragged: their bottom right corner is kept, in UIParent's units.
function B:Dropped(f)
    f:StopMovingOrSizing()
    f:SetUserPlaced(false) -- placed by this, not the game's layout cache
    local p, scale = self.db.profile, f:GetScale()
    p.x, p.y = f:GetRight() * scale - UIParent:GetWidth(), f:GetBottom() * scale
    self:PlaceBags()
    HST:RefreshSettings()
end

function B:HookBags()
    local f = Combined()
    if self.bagsHooked or not (f and UpdateContainerFrameAnchors) then return end
    self.bagsHooked = true
    hooksecurefunc("UpdateContainerFrameAnchors", function() B:PlaceBags() end)
    -- Dragged by any spot the item buttons don't cover. Hooks can't be removed; each checks the settings.
    f:RegisterForDrag("LeftButton")
    f:HookScript("OnDragStart", function(frame)
        if B:IsEnabled() and B.db.profile.move then frame:StartMoving(); B.dragging = true end
    end)
    f:HookScript("OnDragStop", function(frame)
        if B.dragging then B.dragging = nil; B:Dropped(frame) end
    end)
    -- The game shows (or hides) its own Clean Up button on the combined bags as it updates them.
    if f.UpdateSearchBox then hooksecurefunc(f, "UpdateSearchBox", function() B:UpdateSortButton() end) end
    f:HookScript("OnHide", function(frame)
        if frame:IsShown() then return end -- the whole UI hidden (Alt+Z): it comes back with the bags
        if B.sortButton then B.sortButton:Hide() end
    end)
end

---------------------------------------------------------------------------
-- The Clean Up button, when the game's own isn't on the combined bags.
---------------------------------------------------------------------------
function B:UpdateSortButton()
    local f = Combined()
    if not f then return end
    local native = BagItemAutoSortButton
    local missing = self:IsEnabled() and self.db.profile.sortButton and f:IsShown()
        and not (native and native:IsShown() and native:GetParent() == f)
    if missing and not self.sortButton and C_Container.SortBags then
        local b = CreateFrame("Button", "HastesSuperTweaksBagSort", f)
        b:SetSize(28, 26)
        b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -9, -34)
        -- The game's own Clean Up art, or a broom where the client lacks it.
        if ns.HasAtlas("bags-button-autosort-up") then
            b:SetNormalAtlas("bags-button-autosort-up")
            b:SetPushedAtlas("bags-button-autosort-down")
        else
            b:SetNormalTexture("Interface\\Icons\\INV_Pet_Broom")
        end
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetScript("OnClick", function() B:Sort() end)
        b:SetScript("OnEnter", function(button)
            ns.Widgets.ShowTooltip(button, BAG_CLEANUP_BAGS or "Clean Up Bags", BAG_CLEANUP_BAGS_DESCRIPTION)
        end)
        b:SetScript("OnLeave", function(button) ns.Widgets.HideTooltip(button) end)
        self.sortButton = b
    end
    if self.sortButton then self.sortButton:SetShown(missing and true or false) end
end

function B:Sort()
    if not C_Container.SortBags then return end
    if SOUNDKIT and SOUNDKIT.UI_BAG_SORTING_01 then PlaySound(SOUNDKIT.UI_BAG_SORTING_01) end
    C_Container.SortBags()
end
-- /hst sort cleans up your bags, with Bag Tweaks on.
HST.commands.sort = function()
    if not B:IsEnabled() then return HST:Print("Turn on Bag Tweaks to clean up your bags with /hst sort.") end
    if not C_Container.SortBags then return HST:Print("This client has no Clean Up Bags.") end
    B:Sort()
end

---------------------------------------------------------------------------
-- The free-slot count on the backpack button: the game counts every empty slot, quivers, ammo pouches, soul bags
-- and profession bags included, though most items can't go in them. Recounted right after the game counts.
---------------------------------------------------------------------------
-- Free slots any item fits in, and a list of the special bags' free slots ({ name, free }).
function B.FreeSlots(withSpecial)
    local free, special = 0, withSpecial and {} or nil
    for bag = 0, NUM_BAG_SLOTS do
        local count, family = C_Container.GetContainerNumFreeSlots(bag)
        if (family or 0) == 0 then
            free = free + (count or 0)
        elseif special and C_Container.GetContainerNumSlots(bag) > 0 then
            local name = C_Container.GetBagName(bag)
            special[#special + 1] = { name or "Bag " .. bag, count or 0 }
        end
    end
    return free, special
end

local function BackpackCount(button)
    return button.FreeSlots or button.Count or _G[button:GetName() .. "Count"]
end

function B:UpdateFreeSlots()
    local button = MainMenuBarBackpackButton
    if not (button and self:IsEnabled() and self.db.profile.freeSlots) then return end
    local text = BackpackCount(button)
    if not text then return end
    local free = B.FreeSlots()
    -- The game writes its count and freeSlots together: the same count is already shown.
    if button.freeSlots == free then return end
    text:SetText("(" .. free .. ")")
    button.freeSlots = free -- what the game's own tooltip line says
end

function B:HookBackpack()
    local button = MainMenuBarBackpackButton
    if self.backpackHooked or not button then return end
    self.backpackHooked = true
    if button.UpdateFreeSlots then
        hooksecurefunc(button, "UpdateFreeSlots", function() B:UpdateFreeSlots() end)
    elseif MainMenuBarBackpackButton_UpdateFreeSlots then
        hooksecurefunc("MainMenuBarBackpackButton_UpdateFreeSlots", function() B:UpdateFreeSlots() end)
    end
    button:HookScript("OnEnter", function(self)
        if not (B:IsEnabled() and B.db.profile.freeSlots) or not GameTooltip:IsOwned(self) then return end
        local _, special = B.FreeSlots(true)
        if #special == 0 then return end
        for _, bag in ipairs(special) do GameTooltip:AddDoubleLine(bag[1], bag[2] .. " free", 0.7, 0.7, 0.7, 1, 1, 1) end
        GameTooltip:Show()
    end)
end

-- The game's own count, back as it was (turned off).
local function RecountBackpack()
    local button = MainMenuBarBackpackButton
    if not button then return end
    if button.UpdateFreeSlots then button:UpdateFreeSlots()
    elseif MainMenuBarBackpackButton_UpdateFreeSlots then MainMenuBarBackpackButton_UpdateFreeSlots() end
end

---------------------------------------------------------------------------
-- Auto-Equip Bags: puts new plain bags in an empty bag slot, or swaps out your smallest bag if the new one has more
-- slots. Listens to BAG_UPDATE_DELAYED only while autoEquip is turned on.
---------------------------------------------------------------------------
local CONTAINER = Enum and Enum.ItemClass and Enum.ItemClass.Container or 1
local PLAIN_BAG = Enum and Enum.ItemContainerSubclass and Enum.ItemContainerSubclass.Bag or 0
local BIND_ON_EQUIP = 2
local function NumBagSlots() return NUM_BAG_SLOTS or 4 end
local inventorySlots = {}
local function InventorySlot(bag)
    local slot = inventorySlots[bag]
    if not slot then
        slot = C_Container.ContainerIDToInventoryID(bag)
        inventorySlots[bag] = slot
    end
    return slot
end
local function EquippedBag(bag) return GetInventoryItemID("player", InventorySlot(bag)) end
local ItemInfo = C_Item.GetItemInfo
local ItemInfoInstant = C_Item.GetItemInfoInstant

B.plain, B.sizes = {}, {}
function B:IsPlainBag(itemID)
    local plain = self.plain[itemID]
    if plain == nil then
        local _, _, _, _, _, classID, subclassID = ItemInfoInstant(itemID)
        plain = classID == CONTAINER and subclassID == PLAIN_BAG
        self.plain[itemID] = plain
    end
    return plain
end

local function SlotsPattern()
    local format = (CONTAINER_SLOTS or "%d Slot %s"):gsub("%%%d%$", "%%")
    format = format:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    return "^" .. format:gsub("%%d", "(%%d+)"):gsub("%%s", ".-") .. "$"
end
local slotsPattern
-- A bag's slots (0 when its tooltip doesn't say), or nil while the game hasn't loaded it.
function B:BagSize(itemID)
    local size = self.sizes[itemID]
    if size then return size end
    slotsPattern = slotsPattern or SlotsPattern()
    local lines = ns.ItemTooltipLines(itemID)
    if not lines then return nil end
    for _, line in ipairs(lines) do
        size = tonumber(line:match(slotsPattern))
        if size then
            self.sizes[itemID] = size
            return size
        end
    end
    return 0
end

local loose = {}
function B:CountBags()
    local all = self.spare or {}
    wipe(all); wipe(loose)
    for bag = 0, NumBagSlots() do
        local slots = C_Container.GetContainerNumSlots(bag)
        if bag > 0 then
            local id = EquippedBag(bag)
            if id and slots == 0 then return nil end
            if id and self:IsPlainBag(id) then all[id] = (all[id] or 0) + 1 end
        elseif slots == 0 then return nil
        end
        for slot = 1, slots do
            local id = C_Container.GetContainerItemID(bag, slot)
            if id and self:IsPlainBag(id) then
                all[id] = (all[id] or 0) + 1
                loose[id] = (loose[id] or 0) + 1
            end
        end
    end
    return all, loose
end

function B:BagAllowed(id, info)
    if info.isBound then return true, false end
    local name, _, _, _, _, _, _, _, _, _, _, _, _, bindType = ItemInfo(id)
    if not name then return nil end
    local binds = bindType == BIND_ON_EQUIP
    return not binds or self.db.profile.autoEquipBoe, binds
end

-- The biggest new bag, and whether one of them is still loading. A bag whose size isn't known yet counts as the
-- smallest: it goes in an empty bag slot, or waits (loading) until it is.
function B:BestBag()
    local best, loading, possible = nil, false, {}
    for bag = 0, NumBagSlots() do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local id = C_Container.GetContainerItemID(bag, slot)
            if id and self.pending[id] then
                local info = C_Container.GetContainerItemInfo(bag, slot)
                local allowed, binds
                local size
                if info and not info.isLocked then
                    allowed, binds = self:BagAllowed(id, info)
                    size = allowed and self:BagSize(id)
                    if allowed == nil or allowed and not size then
                        loading = true
                        ItemInfo(id) -- asks the game for it
                    end
                end
                if allowed ~= false then possible[id] = true end
                if allowed and (not best or (size or 0) > best.size) then
                    best = { bag = bag, slot = slot, id = id, size = size or 0, loading = not size, binds = binds,
                        link = info.hyperlink }
                end
            end
        end
    end
    for id in pairs(self.pending) do
        if not possible[id] then self.pending[id] = nil end
    end
    return best, loading
end

-- A new bag's details arriving: listened to only while one waits for them.
function B:AwaitBag(on)
    if on == (self.awaiting or false) then return end
    self.awaiting = on
    if on then self.events:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    else self.events:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
end

function B:TargetBag(new)
    local target, old, fewest
    for bag = 1, NumBagSlots() do
        local id = EquippedBag(bag)
        if not id then return bag end
        local slots = C_Container.GetContainerNumSlots(bag)
        if self:IsPlainBag(id) and slots < new.size
            and (not fewest or slots < fewest or (slots == fewest and target == new.bag)) then
            target, old, fewest = bag, id, slots
        end
    end
    return target, old, fewest
end

local function FreeBagSlot(except)
    for bag = 0, NumBagSlots() do
        if bag ~= except then
            local free, family = C_Container.GetContainerNumFreeSlots(bag)
            if (free or 0) > 0 and family == 0 then
                for slot = 1, C_Container.GetContainerNumSlots(bag) do
                    if not C_Container.GetContainerItemID(bag, slot) then return bag, slot end
                end
            end
        end
    end
end

B.REPORT_FOR = 30
function B:ReportBag()
    local done = self.done
    if EquippedBag(done.bag) ~= done.id then
        if GetTime() - done.at > self.REPORT_FOR then self.done = nil end
        return
    end
    self.done = nil
    if not self.db.profile.autoEquipAnnounce then return end
    local size = C_Container.GetContainerNumSlots(done.bag)
    if done.old then
        HST:Print(string.format("Replaced %s (%d slots) with %s (%d slots).", done.old, done.oldSize, done.link, size))
    else
        HST:Print(string.format("Equipped %s (%d slots).", done.link, size))
    end
end

function B:EquipBag()
    if InCombatLockdown() then self.blocked = true; return self.events:RegisterEvent("PLAYER_REGEN_ENABLED") end
    if GetCursorInfo() then self.blocked = true; return self.events:RegisterEvent("CURSOR_CHANGED") end
    self.events:UnregisterEvent("CURSOR_CHANGED")
    local new, loading = self:BestBag()
    self:AwaitBag(loading)
    if not new then return end
    local target, old, oldSize = self:TargetBag(new)
    if not target then
        if not new.loading then self.pending[new.id] = nil end
        return
    end
    if target == new.bag then
        local bag, slot = FreeBagSlot(target)
        if self.moved == new.id or not bag then self.pending[new.id] = nil; return end
        self.moved = new.id
        C_Container.PickupContainerItem(new.bag, new.slot)
        C_Container.PickupContainerItem(bag, slot)
        return
    end
    self.moved = nil
    self.pending[new.id] = self.pending[new.id] > 1 and self.pending[new.id] - 1 or nil
    C_Container.PickupContainerItem(new.bag, new.slot)
    PutItemInBag(InventorySlot(target))
    if not new.binds and GetCursorInfo() then ClearCursor() end
    self.done = { at = GetTime(), bag = target, id = new.id, link = new.link,
        old = old and (select(2, ItemInfo(old)) or "your old bag"), oldSize = oldSize }
end

function B:UpdateAutoBags()
    local all, found = self:CountBags()
    if not all then return end
    local seen = self.seen
    self.seen, self.spare = all, seen
    if not seen then return end
    local pending = self.pending
    for id, count in pairs(all) do
        local gained = count - (seen[id] or 0)
        if gained > 0 then pending[id] = (pending[id] or 0) + gained end
    end
    for id, count in pairs(pending) do
        if count > (found[id] or 0) then pending[id] = found[id] end
    end
    if self.done then self:ReportBag() end
    if next(pending) then return self:EquipBag() end
    self:AwaitBag(false)
    if self.blocked then
        self.blocked = nil
        self.events:UnregisterEvent("CURSOR_CHANGED")
        self.events:UnregisterEvent("PLAYER_REGEN_ENABLED")
    end
end

function B:SyncAutoBags()
    if not self.events then return end
    local want = self:IsEnabled() and self.db.profile.autoEquip
    if want then
        if not self.autoEquipping then
            self.autoEquipping = true
            self.generation, self.cursorQueued = (self.generation or 0) + 1, nil
            self.seen, self.spare, self.pending, self.done, self.moved, self.blocked = nil, nil, {}, nil, nil, nil
            self.events:RegisterEvent("BAG_UPDATE_DELAYED")
            self:UpdateAutoBags()
        end
    elseif self.autoEquipping then
        self.autoEquipping = nil
        self.generation, self.cursorQueued = (self.generation or 0) + 1, nil
        self.pending = {}
        self:AwaitBag(false)
        self.events:UnregisterEvent("BAG_UPDATE_DELAYED")
        self.events:UnregisterEvent("CURSOR_CHANGED")
        self.events:UnregisterEvent("PLAYER_REGEN_ENABLED")
    end
end

---------------------------------------------------------------------------
-- Clean Up and new items, set at every login and whenever chosen.
---------------------------------------------------------------------------
function B:SetDirections()
    local p = self.db.profile
    if p.sortRight ~= "GAME" and C_Container.SetSortBagsRightToLeft then C_Container.SetSortBagsRightToLeft(p.sortRight == "ON") end
    if p.insertLeft ~= "GAME" and C_Container.SetInsertItemsLeftToRight then C_Container.SetInsertItemsLeftToRight(p.insertLeft == "ON") end
end

function B:Apply()
    if not self:IsEnabled() then return end
    self:HookBags()
    self:HookBackpack()
    self:SetDirections()
    self:UpdateSortButton()
    self:SyncAutoBags()
    -- Placed the game's way again first, so a reset position or scale takes effect at once.
    if UpdateContainerFrameAnchors and Combined() and Combined():IsShown() then UpdateContainerFrameAnchors() end
    if self.db.profile.freeSlots then self:UpdateFreeSlots() else RecountBackpack() end
end

-- Only the first entering the world after login matters; later ones are loading screens.
ns.Listen(B, { "PLAYER_ENTERING_WORLD" }, function(self, event, arg, success)
    if event == "PLAYER_ENTERING_WORLD" then
        self.events:UnregisterEvent("PLAYER_ENTERING_WORLD")
        if arg then self:SetDirections() end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if success ~= false and self.pending[arg] then self:EquipBag() end
    elseif event == "CURSOR_CHANGED" then
        if self.cursorQueued then return end
        self.cursorQueued = true
        local generation = self.generation
        C_Timer.After(0, function()
            if self.generation ~= generation or not (self:IsEnabled() and self.db.profile.autoEquip) then return end
            self.cursorQueued = nil
            self:UpdateAutoBags()
        end)
    elseif event == "PLAYER_REGEN_ENABLED" then
        self.events:UnregisterEvent("PLAYER_REGEN_ENABLED")
        if self.db.profile.autoEquip and self.pending and next(self.pending) then self:EquipBag() end
    elseif event == "BAG_UPDATE_DELAYED" and self.db.profile.autoEquip then
        self:UpdateAutoBags()
    end
end)
function B:OnListen() self:Apply() end
function B:OnUnlisten()
    self:SyncAutoBags()
    self:UpdateSortButton()
    if UpdateContainerFrameAnchors and Combined() and Combined():IsShown() then UpdateContainerFrameAnchors() end
    RecountBackpack()
end

-- Auto-Equip Bags, folded in.
ns.Retire("AutoBags", {
    into = "BagTweaks", defaults = { boe = false, announce = true }, enabledByDefault = false,
    adopt = function(read, write, wasOn, _, hostWasOn)
        if wasOn then write.autoEquip = true end
        if read("boe") then write.autoEquipBoe = true end
        if not read("announce") then write.autoEquipAnnounce = false end
        if wasOn and not hostWasOn then
            write.move, write.freeSlots, write.sortButton = false, false, false
            -- These have no switch: the game's own size and directions are their off.
            write.scale, write.sortRight, write.insertLeft = nil, nil, nil
        end
    end,
})
