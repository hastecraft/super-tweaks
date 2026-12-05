-- Hide Ghost Effect: turns off the gray, blurred screen you see while dead or a ghost (the game's ffxDeath console
-- setting), and puts it back as it was when switched off.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local D = HST:NewFeature("HideGhostEffect", {
    name = "Hide Ghost Effect", category = "interface", order = 8, enabledByDefault = false,
    summary = "Keeps your screen in color while you're dead or a ghost.",
    description = "Turns off the gray, blurred screen you see while you're dead or a ghost.",
})
ns.HideGhostEffect = D
local CVAR = "ffxDeath"

-- Settings preview: a spirit icon that starts gray, as the ghost effect shows it, and turns to color.
function D.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstGhost
    if not v then
        v = {}
        frame.hstGhost = v
        v.slot = W.Slot(frame, "Interface\\Icons\\Spell_Holy_Resurrection", 48)
        v.gray = v.slot:CreateTexture(nil, "OVERLAY")
        v.gray:SetAllPoints(v.slot.icon)
        v.gray:SetTexture("Interface\\Icons\\Spell_Holy_Resurrection")
        v.gray:SetTexCoord(v.slot.icon:GetTexCoord())
        v.gray:SetDesaturated(true)
        v.gray:SetVertexColor(0.7, 0.7, 0.7)
        W.Column(frame, { v.slot })
    end
    -- Gray for the first third, fading to color over the second, in color for the rest.
    W.Loop(frame, 3, function(t)
        v.gray:SetAlpha(1 - W.Ease(t, 1, 2))
    end, 3)
end

-- The setting's value (nil on a client without it), and setting it (see ns.ReadCVar and ns.WriteCVar).
local function Read() return ns.ReadCVar(CVAR) end
local function Write(value) ns.WriteCVar(CVAR, value) end

-- Turns the effect off, keeping (account-wide, as the setting is) what it was before this first changed it.
function D:Apply()
    local current = Read()
    if current == nil or ns.SameCVar(current, "0") then return end
    local saved = self.db.global
    if saved.before == nil then saved.before = current end
    Write("0")
end

function D:OnInitialize()
    self.db = HST.db:RegisterNamespace(self:GetName(), { global = {} })
end

-- Entering the world (logging in, reloading, every loading screen) sets it again, in case the game put it back.
ns.Listen(D, { "PLAYER_ENTERING_WORLD" }, function(self) self:Apply() end)
function D:OnListen() self:Apply() end

-- Turned off, the setting goes back to what it was, unless it was changed meanwhile.
function D:OnUnlisten()
    local saved = self.db.global
    local before = saved.before
    if before == nil then return end
    saved.before = nil
    if ns.SameCVar(Read(), "0") then Write(before) end
end
