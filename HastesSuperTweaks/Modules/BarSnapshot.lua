-- UI & Bar Snapshots: save and restore action bars, keybinds, and character macros per class/spec/alt, with compact
-- export/import strings for sharing across accounts or clients, plus automatic Edit Mode layout backups.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local W = ns.Widgets

local M = HST:NewFeature("BarSnapshot", {
    name = "UI & Bar Snapshots", category = "interface", order = 10, command = "bars", enabledByDefault = false,
    summary = "Saves action bars, keybinds, macros and Edit Mode layouts.",
    examples = { "restoreBars", "restoreBinds", "restoreMacros", "backupAtLogin" },
    description = "Saves your action bars, keybinds and character macros as named profiles to load on any spec or "
        .. "character or share as text, and backs up your Edit Mode layouts to restore after a crash or gamepad switch.",
})
ns.BarSnapshot = M

local format, floor = string.format, math.floor
local MAX_SLOTS = 120
-- WoW Forever has room for more character macros than older clients.
local MACROS = Constants and Constants.MacroConsts
local MAX_ACCOUNT_MACROS = MACROS and MACROS.MAX_ACCOUNT_MACROS or 120
local MAX_CHAR_MACROS = MACROS and MACROS.MAX_CHARACTER_MACROS or 18

local function OwnLayouts(info)
    return type(info) == "table" and type(info.layouts) == "table" and #info.layouts or 0
end

local function GetEditModeBackup(m)
    local backup = m.db.char.editModeBackup
    if not backup then
        -- Carry over any Edit Mode backup saved earlier by Game Settings.
        local gs = ns.GameSettings
        local old = gs and gs.db and gs.db.char and gs.db.char.backup
        if old and old.layouts then
            m.db.char.editModeBackup = old
            gs.db.char.backup = nil
            backup = old
        end
    end
    return backup
end

function M:BackupEditMode(quiet)
    if not (C_EditMode and C_EditMode.GetLayouts) then
        if not quiet then HST:Print("This client doesn't support Edit Mode layout backups.") end
        return
    end
    local info = C_EditMode.GetLayouts()
    local count = OwnLayouts(info)
    if count == 0 then
        if not quiet then HST:Print("You have no Edit Mode layouts of your own to back up; the last backup is kept.") end
        return
    end
    self.db.char.editModeBackup = { at = time(), layouts = info }
    if not quiet then HST:Print(format("Backed up %d Edit Mode %s.", count, count == 1 and "layout" or "layouts")) end
end

function M:RestoreEditMode()
    local backup = GetEditModeBackup(self)
    if not backup then return HST:Print("There's no Edit Mode backup to restore.") end
    if InCombatLockdown() then return HST:Print("Can't restore during combat. Try again after the fight.") end
    if not (C_EditMode and C_EditMode.SaveLayouts) then return HST:Print("This client doesn't support Edit Mode layout restore.") end
    C_EditMode.SaveLayouts(backup.layouts)
    ReloadUI()
end

function M:EditModeBackupText()
    local backup = GetEditModeBackup(self)
    if not backup then return "No backup yet on this character." end
    local count = OwnLayouts(backup.layouts)
    return format("Last backup: %s, %d %s.", date("%Y-%m-%d %H:%M", backup.at), count, count == 1 and "layout" or "layouts")
end

ns.Configure(M, {
    restoreBars = true,
    restoreBinds = true,
    restoreMacros = true,
    clearEmpty = false,
    backupAtLogin = true,
}, function(m)
    local profile, option = ns.OptionsFor(m)
    local function noEditMode() return not (C_EditMode and C_EditMode.GetLayouts) end
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "Bars & Keybinds", order = 1, args = {
            restore = ns.Section("What to restore", 1, {
                restoreBars = option("toggle", "restoreBars", "Restore Action Bars", 1),
                restoreBinds = option("toggle", "restoreBinds", "Restore Keybinds", 2),
                restoreMacros = option("toggle", "restoreMacros", "Restore Character Macros", 3),
                clearEmpty = option("toggle", "clearEmpty", "Clear Extra Slots", 4,
                    { desc = "Remove existing actions from bar slots that were empty when the snapshot was taken." }),
                open = { type = "execute", name = "Open Window", order = 5,
                    func = function() m:ToggleWindow(true) end },
            }),
        } },
        editMode = { type = "group", name = "Edit Mode Backup", order = 2, args = {
            backup = ns.Section("Edit Mode backup", 1, {
                help = { type = "description", order = 0, name = function() return "Saves your Edit Mode layouts on "
                    .. "this character, to restore if the game loses them (after a crash, or switching between gamepad "
                    .. "and keyboard). " .. m:EditModeBackupText() end },
                backupAtLogin = ns.Option(profile, "toggle", "backupAtLogin", "Backup on Login", 1,
                    { desc = "Backs up your Edit Mode layouts at every login, only while you have layouts of your own "
                        .. "so losing them never replaces a good backup.", disabled = noEditMode }),
                now = { type = "execute", name = "Back up now", order = 2, disabled = noEditMode,
                    func = function() m:BackupEditMode() end },
                restore = { type = "execute", name = "Restore", order = 3, confirm = true,
                    confirmText = "Restore your Edit Mode layouts from the backup? Your interface reloads to load them.",
                    disabled = function() return noEditMode() or not GetEditModeBackup(m) end,
                    func = function() m:RestoreEditMode() end },
            }),
        } },
    } }
end)
M.defaults.global = { snapshots = {} }
M.defaults.char = {}

---------------------------------------------------------------------------
-- Settings preview
---------------------------------------------------------------------------
function M.info.preview(frame)
    local v = frame.hstBarSnap
    if not v then
        v = { slots = {} }
        frame.hstBarSnap = v
        local panel = W.Panel(frame, 198, 90)
        local title = W.Text(panel, "GameFontNormalSmall", W.C.title)
        title:SetPoint("TOPLEFT", 10, -8)
        title:SetText("Warlock PvE, 38 keybinds")
        for i = 1, 6 do
            local box = CreateFrame("Frame", nil, panel)
            box:SetSize(24, 24)
            box:SetPoint("TOPLEFT", 10 + (i - 1) * 30, -28)
            box.bg = W.Fill(box, W.C.field)
            box.bg:SetAllPoints()
            W.Border(box, W.C.line)
            local lbl = W.Text(box, "GameFontHighlightSmall", W.C.accent, "CENTER")
            lbl:SetAllPoints()
            lbl:SetText(({"Q", "E", "R", "T", "F", "X"})[i])
            v.slots[i] = box
        end
        local btn = W.GameButton(panel, "Restore Snapshot", 136)
        btn:SetPoint("BOTTOM", 0, 8)
        v.btn = btn
        W.Column(frame, { panel })
    end
    W.Loop(frame, 3.6, function(t)
        local lit = floor(t / 0.45) % 7
        for i, box in ipairs(v.slots) do
            box:SetAlpha(i <= lit and 1 or 0.35)
        end
        v.btn:SetLit(t > 2.4)
    end)
end

---------------------------------------------------------------------------
-- Export and import strings (HSTB1:, HSTB1R: uncompressed), through the game's own encoder. These strings are passed
-- between players, so nothing in one is ever run: CBOR carries data and nothing else.
---------------------------------------------------------------------------
function M:ExportString(name)
    local snap = self.db.global.snapshots[name]
    if not snap then return nil, "Snapshot not found" end
    local E = C_EncodingUtil
    local ok, raw = pcall(E.SerializeCBOR, { name = name, snap = snap })
    if ok and raw then
        local cok, comp = pcall(E.CompressString, raw)
        if cok and comp then
            local bok, b64 = pcall(E.EncodeBase64, comp)
            if bok and b64 then return "HSTB1:" .. b64 end
        end
        local bok, b64 = pcall(E.EncodeBase64, raw)
        if bok and b64 then return "HSTB1R:" .. b64 end
    end
    return nil, "Couldn't make a string from that snapshot."
end

-- An imported string is whatever was pasted in. Restore puts its entries straight into the game's own calls, so only
-- entries shaped the way Capture writes them are kept; anything else is dropped rather than carried into SetBinding.
local KINDS = { spell = true, item = true, macro = true, equipmentset = true }
local function CleanBars(bars)
    local kept = {}
    if type(bars) ~= "table" then return kept end
    for slot, entry in pairs(bars) do
        if type(slot) == "number" and type(entry) == "table" and KINDS[entry.t] then
            local id, name = entry.id, entry.n
            -- Restore hands each of these to the game: a spell ID is a number, a macro or spell name a string, and an
            -- equipment set is named. Anything else goes, rather than throwing partway through a restore.
            local ok
            if entry.t == "spell" then
                ok = (id == nil or type(id) == "number") and (name == nil or type(name) == "string")
                    and (id ~= nil or name ~= nil)
            elseif entry.t == "macro" then
                ok = type(name) == "string" and name ~= ""
            elseif entry.t == "equipmentset" then
                ok = type(id) == "string" or type(id) == "number"
            else
                ok = type(id) == "number"
            end
            if ok then kept[slot] = entry end
        end
    end
    return kept
end

local function CleanBinds(binds)
    local kept = {}
    if type(binds) ~= "table" then return kept end
    for command, keys in pairs(binds) do
        if type(command) == "string" and command ~= "" and type(keys) == "table" then
            -- A binding can be saved as { nil, "SHIFT-1" }, so the keys are walked by their own places, not by #keys.
            local list
            for i = 1, 2 do
                local key = keys[i]
                if type(key) == "string" and key ~= "" then
                    list = list or {}
                    list[#list + 1] = key
                end
            end
            if list then kept[command] = list end
        end
    end
    return kept
end

local function CleanMacros(macros)
    local kept = {}
    if type(macros) ~= "table" then return kept end
    for i = 1, #macros do
        local mac = macros[i]
        if type(mac) == "table" and type(mac.n) == "string" and mac.n ~= "" then
            kept[#kept + 1] = {
                n = mac.n,
                body = type(mac.body) == "string" and mac.body or "",
                icon = type(mac.icon) == "number" and mac.icon or 134400,
            }
        end
    end
    return kept
end

function M:ImportString(text, overrideName)
    text = ns.Trim(text or "")
    local prefix, body = text:match("^(HSTB%w+):(.+)$")
    if not prefix or (prefix ~= "HSTB1" and prefix ~= "HSTB1R") then
        return nil, "That isn't a Bar Snapshot string."
    end
    local E = C_EncodingUtil
    local damaged = "That snapshot string is damaged or cut short. Copy it again."
    local ok, raw = pcall(E.DecodeBase64, body)
    if not ok or not raw then return nil, damaged end
    if prefix == "HSTB1" then
        local dok, decomp = pcall(E.DecompressString, raw)
        if not dok or not decomp then return nil, damaged end
        raw = decomp
    end
    local cok, data = pcall(E.DeserializeCBOR, raw)
    if not cok or type(data) ~= "table" or type(data.snap) ~= "table" then return nil, damaged end
    local snap = data.snap
    local given = overrideName or data.name
    local name = ns.Trim(type(given) == "string" and given or "Imported")
    if name == "" then name = "Imported" end
    self.db.global.snapshots[name] = {
        class = type(snap.class) == "string" and snap.class or "UNKNOWN",
        char = type(snap.char) == "string" and snap.char or "",
        level = type(snap.level) == "number" and snap.level or 0,
        savedAt = type(snap.savedAt) == "number" and snap.savedAt or time(),
        bars = CleanBars(snap.bars),
        binds = CleanBinds(snap.binds),
        macros = CleanMacros(snap.macros),
    }
    self:RefreshUI()
    return name
end

---------------------------------------------------------------------------
-- Capture & Restore
---------------------------------------------------------------------------
function M:Capture(name)
    name = ns.Trim(name or "")
    if name == "" then
        local ch = ns.PlayerName() or "Character"
        local cls = select(2, UnitClass("player")) or ""
        name = ch .. (cls ~= "" and (" (" .. cls:sub(1, 1) .. cls:sub(2):lower() .. ")") or "")
    end

    local bars, barCount = {}, 0
    if GetActionInfo then
        for slot = 1, MAX_SLOTS do
            local kind, id = GetActionInfo(slot)
            if kind then
                barCount = barCount + 1
                if kind == "spell" then
                    bars[slot] = { t = "spell", id = id, n = ns.SpellName(id) }
                elseif kind == "item" then
                    bars[slot] = { t = "item", id = id }
                elseif kind == "macro" then
                    local mName
                    if GetMacroInfo then
                        mName = GetMacroInfo(id)
                    end
                    if not mName then mName = C_ActionBar.GetActionText(slot) end
                    bars[slot] = { t = "macro", n = mName or "" }
                elseif kind == "equipmentset" then
                    bars[slot] = { t = "equipmentset", id = id }
                end
            end
        end
    end

    local binds, bindCount = {}, 0
    if GetNumBindings and GetBinding then
        for i = 1, GetNumBindings() do
            -- GetBinding(i) answers command, category, key, key: the category is never one of the keys.
            local cmd, _, k1, k2 = GetBinding(i)
            if cmd then
                if type(k1) ~= "string" then k1 = nil end
                if type(k2) ~= "string" then k2 = nil end
                if k1 or k2 then
                    binds[cmd] = { k1, k2 }
                    bindCount = bindCount + 1
                end
            end
        end
    end

    local macros = {}
    if GetNumMacros and GetMacroInfo then
        local _, numChar = GetNumMacros()
        for i = 1, (numChar or 0) do
            local idx = MAX_ACCOUNT_MACROS + i
            local mName, icon, body = GetMacroInfo(idx)
            if mName then
                macros[#macros + 1] = { n = mName, icon = icon or 134400, body = body or "" }
            end
        end
    end

    local _, class = UnitClass("player")
    self.db.global.snapshots[name] = {
        class = class or "WARRIOR",
        char = ns.PlayerName() or "",
        level = UnitLevel("player"),
        savedAt = time(),
        bars = bars,
        binds = binds,
        macros = macros,
    }
    HST:Print(format("Saved snapshot '%s': %d bar slots, %d keybinds, %d macros.", name, barCount, bindCount, #macros))
    self:RefreshUI()
    return self.db.global.snapshots[name]
end

local function PickupSavedAction(entry)
    if entry.t == "spell" then
        if entry.id and (not IsSpellKnown or IsSpellKnown(entry.id)) then
            C_Spell.PickupSpell(entry.id)
            if GetCursorInfo() then return true end
        end
        if entry.n then
            -- By name: an alt gets the highest rank it knows.
            local info = C_Spell.GetSpellInfo(entry.n)
            local sid = info and info.spellID
            if sid then
                C_Spell.PickupSpell(sid)
                if GetCursorInfo() then return true end
            end
        end
        return false
    elseif entry.t == "item" then
        C_Item.PickupItem(entry.id)
        return GetCursorInfo() ~= nil
    elseif entry.t == "macro" then
        if PickupMacro and entry.n and entry.n ~= "" then
            PickupMacro(entry.n)
            return GetCursorInfo() ~= nil
        end
        return false
    elseif entry.t == "equipmentset" then
        -- GetActionInfo gives an equipment set's NAME, while PickupEquipmentSet takes its ID.
        local setID = type(entry.id) == "number" and entry.id or C_EquipmentSet.GetEquipmentSetID(entry.id)
        if type(setID) ~= "number" then return false end
        C_EquipmentSet.PickupEquipmentSet(setID)
        return GetCursorInfo() ~= nil
    end
    return false
end

function M:Restore(name, opts)
    if InCombatLockdown() then
        HST:Print("Leave combat before restoring a snapshot.")
        return nil
    end
    local snap = self.db.global.snapshots[name]
    if not snap then
        HST:Print(format("No snapshot named '%s'.", tostring(name)))
        return nil
    end
    local p = opts or self.db.profile
    local placed, skipped, bindsRestored, macrosRestored = 0, 0, 0, 0

    -- 1. Character macros first so bar slots referencing them succeed (never overwrite account slots 1..MAX_ACCOUNT_MACROS).
    if p.restoreMacros and snap.macros and CreateMacro then
        local charByName = {}
        if GetNumMacros and GetMacroInfo then
            local _, numChar = GetNumMacros()
            for i = 1, (numChar or 0) do
                local idx = MAX_ACCOUNT_MACROS + i
                local mName = GetMacroInfo(idx)
                if mName and not charByName[mName] then charByName[mName] = idx end
            end
        end
        for _, mac in ipairs(snap.macros) do
            local existing = charByName[mac.n]
            if existing and EditMacro then
                EditMacro(existing, mac.n, mac.icon or 134400, mac.body or "")
                macrosRestored = macrosRestored + 1
            else
                local numChar = GetNumMacros and select(2, GetNumMacros()) or 0
                if numChar < MAX_CHAR_MACROS then
                    local ok, idx = pcall(CreateMacro, mac.n, mac.icon or 134400, mac.body or "", true)
                    if ok then
                        if type(idx) == "number" and idx > MAX_ACCOUNT_MACROS then charByName[mac.n] = idx end
                        macrosRestored = macrosRestored + 1
                    end
                end
            end
        end
    end

    -- 2. Action bars
    if p.restoreBars and snap.bars and PlaceAction then
        ClearCursor()
        for slot = 1, MAX_SLOTS do
            local entry = snap.bars[slot]
            if entry then
                if PickupSavedAction(entry) then
                    PlaceAction(slot)
                    placed = placed + 1
                else
                    skipped = skipped + 1
                end
                ClearCursor()
            elseif p.clearEmpty and C_ActionBar.HasAction(slot) then
                PickupAction(slot)
                ClearCursor()
            end
        end
    end

    -- 3. Keybinds
    if p.restoreBinds and snap.binds and SetBinding then
        for cmd, keys in pairs(snap.binds) do
            if GetBindingKey then
                local old1, old2 = GetBindingKey(cmd)
                if old1 then SetBinding(old1) end
                if old2 then SetBinding(old2) end
            end
            for i = 1, 2 do
                if keys[i] and keys[i] ~= "" then
                    if SetBinding(keys[i], cmd) then bindsRestored = bindsRestored + 1 end
                end
            end
        end
        if SaveBindings and GetCurrentBindingSet then SaveBindings(GetCurrentBindingSet()) end
    end

    HST:Print(format("Restored '%s': %d bar slots, %d keybinds, %d macros%s.",
        name, placed, bindsRestored, macrosRestored, skipped > 0 and format(" (%d skipped)", skipped) or ""))
    return { bars = placed, skipped = skipped, binds = bindsRestored, macros = macrosRestored }
end

function M:Delete(name)
    self.db.global.snapshots[name] = nil
    self:RefreshUI()
end

---------------------------------------------------------------------------
-- UI Window (lazy)
---------------------------------------------------------------------------
local win
local WIN_W, WIN_H, ROW_H = 520, 440, 34

local function CountTable(t)
    local n = 0
    for _ in pairs(t or {}) do n = n + 1 end
    return n
end

local function CreateRow(parent)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_H)
    row.bg = W.Fill(row, W.C.rowOdd)
    row.bg:SetAllPoints()

    row.title = W.Text(row, "GameFontHighlightSmall", W.C.bright)
    row.title:SetPoint("TOPLEFT", 8, -4)
    row.title:SetWidth(270)
    row.title:SetWordWrap(false)

    row.meta = W.Text(row, "GameFontHighlightSmall", W.C.muted)
    row.meta:SetPoint("BOTTOMLEFT", 8, 4)
    row.meta:SetWidth(270)
    row.meta:SetWordWrap(false)

    row.restore = W.ActionButton(row, "Restore", "primary")
    row.restore:SetHeight(24)
    row.restore:Fit(72, 20)
    row.restore:SetScript("OnClick", function()
        if row.snapName then M:Restore(row.snapName) end
    end)

    row.export = W.ActionButton(row, "Export")
    row.export:SetHeight(24)
    row.export:Fit(60, 20)
    row.export:SetScript("OnClick", function()
        if row.snapName and win and win.ioBox then
            local s = M:ExportString(row.snapName)
            if s then
                win.ioBox:SetText(s)
                win.ioBox.edit:HighlightText()
                win.ioBox.edit:SetFocus()
            end
        end
    end)

    row.del = W.ActionButton(row, "Del")
    row.del:SetHeight(24)
    row.del:Fit(44, 20)
    row.del:SetPoint("RIGHT", -6, 0)
    -- Each fitted to its label, so each sits by the one after it rather than at a width guessed for it.
    row.export:SetPoint("RIGHT", row.del, "LEFT", -6, 0)
    row.restore:SetPoint("RIGHT", row.export, "LEFT", -6, 0)
    row.del:SetScript("OnClick", function()
        if row.snapName then M:Delete(row.snapName) end
    end)

    return row
end

function M:RefreshUI()
    if not win then return end
    local names = {}
    for k in pairs(self.db.global.snapshots) do names[#names + 1] = k end
    table.sort(names)
    for i, name in ipairs(names) do
        local snap = self.db.global.snapshots[name]
        local row = win.rows[i]
        if not row then
            row = CreateRow(win.scroll.child)
            row:SetPoint("TOPLEFT", 0, -(i - 1) * (ROW_H + 2))
            row:SetPoint("RIGHT", win.scroll.child, "RIGHT", 0, 0)
            win.rows[i] = row
        end
        row.snapName = name
        row.bg:SetShown(i % 2 == 1)
        row.title:SetText(ns.ClassCode(snap.class) .. name .. "|r")
        row.meta:SetText(format("%d slots, %d keybinds, %d macros",
            CountTable(snap.bars), CountTable(snap.binds), #(snap.macros or {})))
        row:Show()
    end
    for i = #names + 1, #win.rows do win.rows[i]:Hide() end
    win.scroll.child:SetWidth(WIN_W - 34)
    win.scroll:SetContentHeight(math.max(1, #names * (ROW_H + 2)))
    if win.empty then win.empty:SetShown(#names == 0) end
end

local function BuildWindow()
    if win then return win end
    local f = W.Frame("HST_BarSnapshotFrame", "Bar Snapshot", WIN_W, WIN_H, "BarSnapshot")

    -- Save new snapshot row (enterOnly prevents focus-loss double-save when clicking Save Current)
    local nameBox = W.PillInput(f, 350, "", function(val)
        if val ~= "" then
            M:Capture(val)
            f.nameBox:SetText("")
        end
    end, true)
    nameBox:SetPoint("TOPLEFT", 12, -50)
    f.nameBox = nameBox

    local saveBtn = W.ActionButton(f, "Save Current", "primary")
    saveBtn:Fit(130)
    saveBtn:SetPoint("TOPRIGHT", -12, -48)
    saveBtn:SetScript("OnClick", function()
        M:Capture(nameBox:GetText())
        nameBox:SetText("")
    end)
    nameBox:SetHeight(W.CONTROL_H)
    nameBox:ClearAllPoints()
    nameBox:SetPoint("TOPLEFT", 12, -48)

    -- Snapshot list (theme-aware card box with live rounded/square border)
    local listFrame = CreateFrame("Frame", nil, f)
    listFrame:SetPoint("TOPLEFT", 12, -84)
    listFrame:SetPoint("BOTTOMRIGHT", -12, 92)
    W.Box(listFrame, W.C.card, W.C.border)

    f.scroll = W.ScrollArea(listFrame)
    f.scroll:SetPoint("TOPLEFT", 4, -4)
    f.scroll:SetPoint("BOTTOMRIGHT", -10, 4)

    f.empty = W.Text(listFrame, "GameFontHighlight", W.C.muted, "CENTER")
    f.empty:SetPoint("CENTER")
    f.empty:SetText("No snapshots saved yet. Type a name above and click Save Current.")

    -- Export / Import bar
    local ioLbl = W.Text(f, "GameFontHighlightSmall", W.C.muted)
    ioLbl:SetPoint("BOTTOMLEFT", 12, 68)
    ioLbl:SetText("Text to share or import:")

    local ioBox = W.PillInput(f, 384, "")
    ioBox:SetHeight(W.CONTROL_H)
    ioBox:SetPoint("BOTTOMLEFT", 12, 34)
    f.ioBox = ioBox

    local impBtn = W.ActionButton(f, "Import")
    impBtn:Fit(96)
    impBtn:SetPoint("BOTTOMRIGHT", -12, 34)
    impBtn:SetScript("OnClick", function()
        local imported, err = M:ImportString(ioBox:GetText())
        if imported then
            HST:Print("Imported snapshot '" .. imported .. "'.")
            ioBox:SetText("")
        else
            HST:Print("Import failed: " .. tostring(err))
        end
    end)

    f.rows = {}
    win = f
    return f
end

local function OnShow() M:RefreshUI() end

function M:ToggleWindow(forceShow)
    W.ToggleFrame(BuildWindow(), OnShow, forceShow)
end

function M:OnCommand(msg)
    local cmd = ns.Trim(msg or "")
    local sub, rest = cmd:match("^(%S+)%s*(.*)$")
    sub = sub and sub:lower() or ""
    if sub == "settings" or sub == "config" or not self:IsEnabled() then
        return HST:OpenSettings("BarSnapshot")
    end
    if sub == "save" then
        self:Capture(rest)
    elseif sub == "restore" and rest ~= "" then
        self:Restore(rest)
    else
        self:ToggleWindow()
    end
end

HST.commands.bars = function(rest) M:OnCommand(rest) end

ns.Listen(M, { "PLAYER_ENTERING_WORLD" }, function(self, _, initial)
    if initial and self.db.profile.backupAtLogin and C_EditMode and C_EditMode.GetLayouts then
        C_Timer.After(5, function() if self:IsEnabled() and self.db.profile.backupAtLogin then self:BackupEditMode(true) end end)
    end
end)

function M:OnUnlisten()
    if win then win:Hide() end
end

-- Game Settings backed up Edit Mode layouts at every login before this did (its backupAtLogin, on by default): with it
-- on, this comes on to go on doing so. Nothing else here runs by itself.
ns.CarryOver(function(stored, namespaces, profiles)
    local old, host = namespaces.GameSettings, namespaces.BarSnapshot or {}
    host.profiles = host.profiles or {}
    local wanted = false
    for name in pairs(profiles) do
        local saved = old and old.profiles and old.profiles[name]
        if saved and saved.backupAtLogin == false then
            host.profiles[name] = host.profiles[name] or {}
            host.profiles[name].backupAtLogin = false
        else
            wanted = true
        end
    end
    namespaces.BarSnapshot = host
    if stored.GameSettings and wanted and C_EditMode and C_EditMode.GetLayouts then
        HST.db.global.modules.BarSnapshot = true
    end
end)
