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

    button:SetScript("OnClick", function(_, mouse)
        if mouse == "LeftButton" then
            HST:ToggleSettings()
        elseif mouse == "MiddleButton" then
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
        GameTooltip:AddLine("|cffffd100Left-click:|r Toggle settings", 1, 1, 1)
        GameTooltip:AddLine("|cffffd100Middle-click:|r Hide minimap button", 1, 1, 1)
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
