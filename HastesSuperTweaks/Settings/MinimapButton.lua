-- The minimap button: a draggable button on the minimap's edge that opens the settings window. One of the window's
-- own settings (HST:GeneralOptions), on unless global.minimapButton is false; shared by all characters.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local LOGO = "Interface\\AddOns\\HastesSuperTweaks\\Art\\LogoTint"
-- Position around the minimap in degrees (0 = right, 90 = top). Not 225, where LibDBIcon puts other addons' buttons
-- until they're moved.
HST.defaults.global.minimapAngle = 200

local M = {}

-- Standalone windows offered in the right-click quick launcher (only those currently enabled show).
local WINDOWS = {
    { key = "AltDashboard", label = "Alt Dashboard", run = function(m) m:ToggleWindow() end },
    { key = "BarSnapshot", label = "UI & Bar Snapshots", run = function(m) m:ToggleWindow() end },
    { key = "DeathRecap", label = "Death Recap", run = function(m) m:ToggleWindow() end },
    { key = "InstanceTracker", label = "Instance Tracker", run = function(m) m:Toggle() end },
    { key = "FarmTracker", label = "Farm Tracker", run = function() if SlashCmdList.HSTFARM then SlashCmdList.HSTFARM("") end end },
    { key = "EnemyAlerter", label = "Enemy Alerter", run = function() if SlashCmdList.HSTENEMIES then SlashCmdList.HSTENEMIES("") end end },
    { key = "GroupFinder", label = "Group Finder", run = function(m) m:Toggle() end },
    { key = "SuperAuctionHouse", label = "Super Auction House", run = function() if SlashCmdList.HSTSUPERAH then SlashCmdList.HSTSUPERAH("") end end },
}

local menu, catcher
local function CloseMenu()
    if menu then menu:Hide() end
    if catcher then catcher:Hide() end
end

local function MenuRow(parent, i)
    local W = ns.Widgets
    local C = W.C
    local row = parent.rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, parent)
    row:SetHeight(24)
    row.hover = W.Fill(row, C.hover, "HIGHLIGHT")
    row.hover:SetAllPoints()
    row.label = W.Text(row, "GameFontHighlightSmall", C.text, "LEFT")
    row.label:SetPoint("LEFT", 10, 0)
    row.label:SetPoint("RIGHT", -10, 0)
    row.label:SetWordWrap(false)
    row:SetScript("OnEnter", function(self) W.Paint(self.label, C.bright) end)
    row:SetScript("OnLeave", function(self) W.Paint(self.label, self.muted and C.muted or C.text) end)
    row:SetScript("OnClick", function(self)
        W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
        local fn = self.action
        CloseMenu()
        if fn then fn() end
    end)
    parent.rows[i] = row
    return row
end

local function OpenLauncher(anchor)
    local W = ns.Widgets
    local C = W.C
    if menu and menu:IsShown() then return CloseMenu() end
    if not menu then
        catcher = CreateFrame("Button", nil, UIParent)
        catcher:SetAllPoints(UIParent)
        catcher:SetFrameStrata("FULLSCREEN_DIALOG")
        catcher:SetFrameLevel(1)
        catcher:EnableMouse(true)
        catcher:SetScript("OnClick", CloseMenu)
        catcher:Hide()

        menu = CreateFrame("Frame", nil, UIParent)
        menu:SetFrameStrata("FULLSCREEN_DIALOG")
        menu:SetFrameLevel(10)
        menu:SetClampedToScreen(true)
        menu:EnableMouse(true)
        W.Box(menu, C.window, C.btnRim)
        menu.rows = {}
        menu.title = W.Text(menu, "GameFontNormalSmall", C.header, "LEFT")
        menu.title:SetPoint("TOPLEFT", 10, -8)
        menu.title:SetText("Quick windows")
        menu.sep = W.Fill(menu, C.border, "ARTWORK")
        menu.sep:SetHeight(1)
        menu:SetScript("OnHide", function(self)
            if self:IsShown() then return end
            if catcher then catcher:Hide() end
        end)
        menu:Hide()
    end

    local items = {}
    for _, entry in ipairs(WINDOWS) do
        local mod = HST:GetModule(entry.key, true)
        if mod and mod:IsEnabled() and not mod.info.unavailable then
            items[#items + 1] = { label = entry.label, action = function() entry.run(mod) end }
        end
    end
    local splitAt = #items
    items[#items + 1] = { label = "Open Settings", muted = true, action = function() HST:ToggleSettings() end }
    items[#items + 1] = { label = "Setup Wizard", muted = true, action = function() HST:ShowWelcome() end }
    items[#items + 1] = { label = "What's New", muted = true, action = function() HST:ShowWhatsNew() end }

    local y, width = 26, 168
    for i, item in ipairs(items) do
        if i == splitAt + 1 and splitAt > 0 then
            menu.sep:ClearAllPoints()
            menu.sep:SetPoint("TOPLEFT", 8, -(y + 3))
            menu.sep:SetPoint("TOPRIGHT", -8, -(y + 3))
            menu.sep:Show()
            y = y + 8
        elseif splitAt == 0 then
            menu.sep:Hide()
        end
        local row = MenuRow(menu, i)
        row.muted = item.muted
        row.action = item.action
        row.label:SetText(item.label)
        W.Paint(row.label, item.muted and C.muted or C.text)
        width = math.max(width, math.ceil(row.label:GetStringWidth()) + 28)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 4, -y)
        row:SetPoint("TOPRIGHT", -4, -y)
        row:Show()
        y = y + 24
    end
    for i = #items + 1, #menu.rows do menu.rows[i]:Hide() end

    menu:SetSize(width, y + 6)
    menu:ClearAllPoints()
    local x = anchor:GetCenter()
    if x and x > UIParent:GetWidth() / 2 then
        menu:SetPoint("TOPRIGHT", anchor, "BOTTOMLEFT", 0, -4)
    else
        menu:SetPoint("TOPLEFT", anchor, "BOTTOMRIGHT", 0, -4)
    end
    catcher:Show()
    menu:Show()
    W.Unroll(menu, y + 6)
end

-- Places the button on the minimap's edge; square minimaps get the edge of the square.
function M:Place()
    local angle = math.rad(HST.db.global.minimapAngle)
    local x, y = math.cos(angle), math.sin(angle)
    local w, h = Minimap:GetWidth() / 2 + 5, Minimap:GetHeight() / 2 + 5
    if GetMinimapShape and GetMinimapShape() == "SQUARE" then
        x = math.max(-w, math.min(x * w * 1.42, w))
        y = math.max(-h, math.min(y * h * 1.42, h))
    else
        x, y = x * w, y * h
    end
    self.button:ClearAllPoints()
    self.button:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

-- Angle from the minimap's center to the cursor, in degrees.
local function CursorAngle()
    local mx, my = Minimap:GetCenter()
    local px, py = GetCursorPosition()
    local scale = Minimap:GetEffectiveScale()
    return math.deg(math.atan2(py / scale - my, px / scale - mx)) % 360
end

-- Standard minimap button art on a 31 x 31 frame: dark disc, the icon inside it and the round border.
function M:CreateButton()
    local button = CreateFrame("Button", "HastesSuperTweaksMinimapButton", Minimap)
    self.button = button
    button:SetSize(31, 31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    button:RegisterForClicks("AnyUp")
    button:RegisterForDrag("LeftButton")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetSize(20, 20)
    background:SetPoint("TOPLEFT", 7, -5)
    background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    -- The plain logo, not a pixel-exact one: minimap button skins crop icons with SetTexCoord, which would show a strip
    -- of the sizes atlas. In the settings window's logo color, so it follows the theme.
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetSize(18, 18)
    button.icon:SetPoint("TOPLEFT", 7, -6)
    button.icon:SetTexture(LOGO)
    ns.Widgets.Paint(button.icon, ns.Widgets.C.logo)
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    button:SetScript("OnClick", function(b, mouse)
        if mouse == "LeftButton" then
            CloseMenu()
            HST:ToggleSettings()
        elseif mouse == "RightButton" then
            GameTooltip:Hide()
            OpenLauncher(b)
        elseif mouse == "MiddleButton" then
            CloseMenu()
            HST:SetMinimapButton(false)
            HST:RefreshSettings()
            HST:Print("Minimap button hidden. Turn it back on in /hst, under the cog.")
        end
    end)
    button:SetScript("OnDragStart", function(b)
        b:SetScript("OnUpdate", function()
            HST.db.global.minimapAngle = CursorAngle()
            self:Place()
        end)
        GameTooltip:Hide()
    end)
    button:SetScript("OnDragStop", function(b) b:SetScript("OnUpdate", nil) end)
    -- Hidden mid-drag (turned off with a middle-click, or the minimap or the whole UI hidden, e.g. Alt+Z): a hidden
    -- button gets no OnDragStop.
    button:SetScript("OnHide", function(b) b:SetScript("OnUpdate", nil) end)
    button:SetScript("OnEnter", function(b)
        GameTooltip:SetOwner(b, "ANCHOR_LEFT")
        GameTooltip:SetText(HST.title)
        GameTooltip:AddLine("|cffffd100Left-click|r for settings, |cffffd100right-click|r for quick windows", 1, 1, 1)
        GameTooltip:AddLine("|cffffd100Middle-click|r to hide this button", 1, 1, 1)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function(b) ns.Widgets.HideTooltip(b) end)
end

function HST:MinimapButtonOn() return self.db.global.minimapButton ~= false end

-- Shows or hides the button as the setting says; the button is made the first time it shows.
function HST:ApplyMinimapButton()
    if self:MinimapButtonOn() then
        if not M.button then M:CreateButton() end
        M:Place()
        M.button:Show()
    elseif M.button then
        M.button:Hide()
    end
end

function HST:SetMinimapButton(on)
    -- Saved only when off.
    if on then self.db.global.minimapButton = nil else self.db.global.minimapButton = false end
    self:ApplyMinimapButton()
end

-- Minimap Button was a tweak: its on/off comes here. Its place was saved account-wide already.
ns.Retire("MinimapButton", {
    adopt = function(_, _, wasOn) if not wasOn then HST.db.global.minimapButton = false end end,
})
