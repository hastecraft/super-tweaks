-- Game Menu: drag the Escape menu anywhere on screen and scale it to the size you want.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST

local M = HST:NewFeature("GameMenu", {
    name = "Game Menu", category = "interface", order = 9, command = "menu", enabledByDefault = false,
    summary = "Move and resize the Escape game menu.",
    examples = { "move", "scale" },
    description = "Drag the Game Menu anywhere on screen and scale it; it opens where you left it.",
})
ns.GameMenu = M

ns.Configure(M, {
    move = true, x = false, y = false, scale = 1,
}, function(m)
    local function profile() return m.db.profile end
    local function apply() m:Apply() end
    local function option(kind, key, name, order, extra) return ns.Option(profile, kind, key, name, order, extra, apply) end
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            settings = ns.Section("Settings", 1, {
                move = option("toggle", "move", "Drag to move", 1,
                    { desc = "Drag the Game Menu by its header or any empty spot." }),
                scale = option("range", "scale", "Scale", 2, { min = 0.5, max = 1.5, step = 0.05, isPercent = true }),
                reset = { type = "execute", name = "Reset position", order = 3,
                    func = function() local p = m.db.profile; p.x, p.y = false, false; m:Apply() end },
            }),
        } },
    } }
end, "Apply")

---------------------------------------------------------------------------
-- Settings preview: a mini Game Menu that scales down and slides aside.
---------------------------------------------------------------------------
local LABELS = { "Options", "AddOns", "Return" }
function M.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstGameMenu
    if not v then
        v = {}
        frame.hstGameMenu = v
        local stage = CreateFrame("Frame", nil, frame)
        stage:SetSize(180, 108)
        v.stage = stage
        local menu = W.Panel(stage, 104, 92)
        menu:SetPoint("CENTER", stage, "CENTER", 0, 0)
        local title = W.Text(menu, "GameFontNormalSmall", nil, "CENTER")
        title:SetPoint("TOP", 0, -6)
        title:SetText("Game Menu")
        for i, label in ipairs(LABELS) do
            local b = W.GameButton(menu, label, 86)
            b:SetPoint("TOP", 0, -22 - (i - 1) * 22)
            b:SetLit(false)
        end
        v.menu = menu
        W.Column(frame, { stage })
    end
    W.Loop(frame, 4.5, function(t)
        local move = W.Ease(t, 0.5, 1.4) - W.Ease(t, 3.3, 4.1)
        local shrink = W.Ease(t, 1.5, 2.3) - W.Ease(t, 3.3, 4.1)
        local s = 1 - 0.25 * shrink
        v.menu:SetScale(s)
        v.menu:ClearAllPoints()
        v.menu:SetPoint("CENTER", v.stage, "CENTER", (30 * move) / s, (6 * move) / s)
    end)
end

local function Menu() return _G.GameMenuFrame end

function M:WaitCombat(action)
    self.pending = action
    if not self.waiter then
        self.waiter = CreateFrame("Frame")
        self.waiter:SetScript("OnEvent", function(frame)
            frame:UnregisterEvent("PLAYER_REGEN_ENABLED")
            local todo = M.pending
            M.pending = nil
            if todo == "apply" then M:Apply()
            elseif todo == "place" then M:Place()
            elseif todo == "restore" then M:Restore() end
        end)
    end
    self.waiter:RegisterEvent("PLAYER_REGEN_ENABLED")
end

function M:Place()
    local f = Menu()
    if not (f and self:IsEnabled()) then return end
    if InCombatLockdown() then return self:WaitCombat("place") end
    local p = self.db.profile
    self.placing = true
    if p.scale ~= 1 or self.scaled then
        if math.abs(f:GetScale() - p.scale) > 0.001 then f:SetScale(p.scale) end
        self.scaled = p.scale ~= 1 or nil
    end
    if p.move and p.x then
        local scale = f:GetScale()
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "CENTER", p.x / scale, p.y / scale)
        self.moved = true
    elseif self.moved then
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        self.moved = nil
    end
    self.placing = nil
end

function M:Restore()
    local f = Menu()
    if not f then return end
    if InCombatLockdown() then return self:WaitCombat("restore") end
    self.placing = true
    if self.scaled then
        f:SetScale(1)
        self.scaled = nil
    end
    if self.moved then
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        self.moved = nil
    end
    self.placing = nil
end

-- Kept as a center offset from UIParent's center, in UIParent's units, so scaling stays centered in place.
function M:Dropped(f)
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    local cx, cy = f:GetCenter()
    local ux, uy = UIParent:GetCenter()
    local scale = f:GetScale()
    if cx and cy and ux and uy then
        local p = self.db.profile
        p.x = cx * scale - ux
        p.y = cy * scale - uy
    end
    self:Place()
    HST:RefreshSettings()
end

function M:HookMenu()
    local f = Menu()
    if self.hooked or not f then return end
    if InCombatLockdown() then return self:WaitCombat("apply") end
    self.hooked = true
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:HookScript("OnShow", function() if M:IsEnabled() then M:Place() end end)
    -- Re-apply when Blizzard's UIPanel layout (UpdateScaleForFit / UpdateUIPanelPositions) resets scale or anchor.
    hooksecurefunc(f, "SetScale", function()
        if not M.placing and M:IsEnabled() then M:Place() end
    end)
    hooksecurefunc(f, "SetPoint", function()
        if not M.placing and not M.dragging and M:IsEnabled() and M.db.profile.move and M.db.profile.x then
            M:Place()
        end
    end)
    f:HookScript("OnDragStart", function(frame)
        if M:IsEnabled() and M.db.profile.move and not InCombatLockdown() then
            frame:StartMoving()
            M.dragging = true
        end
    end)
    f:HookScript("OnDragStop", function(frame)
        if M.dragging then
            M.dragging = nil
            M:Dropped(frame)
        end
    end)
    f:HookScript("OnHide", function(frame)
        if frame:IsShown() then return end
        if M.dragging then
            M.dragging = nil
            frame:StopMovingOrSizing()
        end
    end)
end

function M:Apply()
    if not self:IsEnabled() then return end
    self:HookMenu()
    local f = Menu()
    if f and f:IsShown() then self:Place() end
end

function M:OnListen() self:Apply() end
function M:OnUnlisten()
    local f = Menu()
    if self.waiter then
        self.waiter:UnregisterEvent("PLAYER_REGEN_ENABLED")
        self.pending = nil
    end
    if not f then return end
    if self.dragging then
        self.dragging = nil
        f:StopMovingOrSizing()
    end
    self:Restore()
end
