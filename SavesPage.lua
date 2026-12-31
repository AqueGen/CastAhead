-- Copyright (c) 2026 AqueGen. All rights reserved. See LICENSE.
local GAP, PAD, HEADER_HEIGHT, TEXT_H = 8, 5, 18, 14
local MAX_SAVE_ICONS, ICON, SAY_W = 5, 18, 76
local PRESS_W, HEALTH_W = SAY_W + MAX_SAVE_ICONS * (ICON + 2), 78
local HIT_MIN, HIT_MAX, WHEN_MIN, INDENT = 160, 280, 140, 15
local MIN_WIDTH = HIT_MIN + PRESS_W + WHEN_MIN + HEALTH_W + 3 * GAP
local MIN_STACKED = 140 + PRESS_W + HEALTH_W + 2 * GAP
local MUTED = "|cffaaaaaa"
local ROLE_NAMES = { DAMAGER = "Damage", HEALER = "Healer", TANK = "Tank" }

-- Under MIN_WIDTH there is no When column: the time goes on a line of its own under the hit.
local function Columns(width)
    if width < MIN_WIDTH then
        local health = width - HEALTH_W
        local press = health - GAP - PRESS_W
        return { hit = { 0, press - GAP }, press = { press, PRESS_W }, health = { health, HEALTH_W } }
    end
    local hit = math.max(HIT_MIN, math.min(HIT_MAX, math.floor(width * 0.3)))
    local press = hit + GAP
    local when = press + PRESS_W + GAP
    return { hit = { 0, hit }, press = { press, PRESS_W }, when = { when, width - HEALTH_W - GAP - when },
             health = { width - HEALTH_W, HEALTH_W } }
end

local function SpellIcon(id)
    local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id)
    return icon and ("|T" .. icon .. ":16|t ") or ""
end

local function Text(parent, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetJustifyH("LEFT")
    fs:SetJustifyV("TOP")
    return fs
end

local function ButtonTip(self)
    local e = self.entry
    if not e then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if e.kind == "item" and e.id then
        GameTooltip:SetItemByID(e.id)
    else
        GameTooltip:SetSpellByID(e.kind == "item" and e.use or e.id)
    end
    GameTooltip:Show()
end

local function HitTip(self)
    local item = self.item
    if not (item and item.id) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetSpellByID(item.id)
    if item.heard then GameTooltip:AddLine("Heard by: " .. item.heard, 0.7, 0.7, 0.7) end
    if item.lead then GameTooltip:AddLine(string.format("Called %.1f s before the hit", item.lead), 0.7, 0.7, 0.7) end
    GameTooltip:Show()
end

local function CreateRow(parent)
    local row = CreateFrame("Button", nil, parent)
    row.name, row.say, row.when, row.health = Text(row), Text(row), Text(row), Text(row)
    row.health:SetJustifyH("RIGHT")
    row.head, row.note = Text(row, "GameFontNormal"), Text(row)
    row.note:SetTextColor(unpack(CastAheadWindow.THEME.muted))
    row.icons, row.iconHits = {}, {}
    for j = 1, MAX_SAVE_ICONS do
        local hit = CreateFrame("Button", nil, row)
        hit:SetSize(ICON, ICON)
        hit:SetScript("OnEnter", ButtonTip)
        hit:SetScript("OnLeave", GameTooltip_Hide)
        local icon = hit:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints()
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        row.icons[j], row.iconHits[j] = icon, hit
    end
    row.rule = row:CreateTexture(nil, "BACKGROUND")
    row.rule:SetPoint("BOTTOMLEFT")
    row.rule:SetPoint("BOTTOMRIGHT")
    row.rule:SetHeight(1)
    row.rule:SetColorTexture(1, 1, 1, 0.06)
    row:SetScript("OnEnter", HitTip)
    row:SetScript("OnLeave", GameTooltip_Hide)
    return row
end

local function Place(row, fs, text, x, y, width)
    fs:SetText(text or "")
    fs:SetShown(text ~= nil)
    if not text then return 0 end
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", row, "TOPLEFT", x, -y)
    fs:SetWidth(width)
    return fs:GetStringHeight()
end

-- Fills the row and returns its height.
local function PaintRow(row, item, width, columns)
    row.item = item
    local hit, head = item.kind == "hit", item.kind == "head"
    local buttons = hit and item.buttons or {}
    local name = (hit or item.kind == "skip") and SpellIcon(item.id) .. item.name or nil
    if name and item.mob then name = name .. "  |cff9999ff" .. item.mob .. "|r" end
    local say = item.say
    if hit and #buttons == 0 then say = say .. "\n" .. MUTED .. "no button in your list|r" end
    for j = 1, MAX_SAVE_ICONS do
        local b = buttons[j]
        row.icons[j]:SetTexture(b and b.icon or nil)
        row.icons[j]:SetDesaturated(not (b and b.available))
        row.icons[j]:SetAlpha(b and b.available and 1 or 0.4)
        row.iconHits[j].entry = b
        row.iconHits[j]:SetShown(b ~= nil and b.icon ~= nil)
        row.iconHits[j]:SetPoint("TOPLEFT", row, "TOPLEFT", columns.press[1] + SAY_W + (j - 1) * (ICON + 2), -PAD + 2)
    end
    row.rule:SetShown(hit)
    row:SetAlpha(item.off and 0.45 or 1)
    local tall = #buttons > 0 and ICON or TEXT_H
    row.name:SetWordWrap(columns.when == nil)
    tall = math.max(tall, Place(row, row.name, name, 0, PAD, hit and columns.hit[2] or width))
    tall = math.max(tall, Place(row, row.say, hit and say or nil, columns.press[1], PAD, #buttons == 0 and PRESS_W or SAY_W))
    if columns.when then
        tall = math.max(tall, Place(row, row.when, hit and (item.when or "-") or nil, columns.when[1], PAD, columns.when[2]))
    end
    local bottom = PAD + tall
    local function Under(fs, text)
        local height = Place(row, fs, text, INDENT, bottom + 2, width - INDENT)
        if height > 0 then bottom = bottom + 2 + height end
    end
    if not columns.when then Under(row.when, hit and item.when and item.when:sub(1, 1):upper() .. item.when:sub(2) or nil) end
    Place(row, row.health, hit and (item.ep and item.ep .. "%" or "-") or nil, columns.health[1], PAD, columns.health[2])
    local title = head and item.text or item.kind == "burst" and "|cff8fb8ff" .. item.text .. "|r" or nil
    Place(row, row.head, title, 0, head and 12 or PAD, width)
    if title then
        row.note:Hide()
        return head and 32 or 22
    end
    if not hit and item.kind ~= "skip" then return Place(row, row.note, item.text, INDENT, 2, width - INDENT) + 4 end
    Under(row.note, hit and item.note or item.kind == "skip" and item.text or nil)
    return bottom + PAD
end

local RESTART = "Restart the game to finish the CastAhead update - defensive calls are off until then."

local BANNER_H = 52
local BANNER_BUTTONS = { saveCalls = "Turn on defensive calls", raidSaves = "Turn on raid defensive calls" }
local BANNER_ON = "Defensive calls are on."

-- The off banner of a defensive calls page: a status line and a button that turns the calls on. Once it was shown
-- on this showing of the page it stays, reading `onText`, so the page does not jump under the cursor.
-- The caller anchors it; Paint returns its height (0 when hidden).
local function Banner(host, key, offText, onText)
    local T = CastAheadWindow.THEME
    local banner = CreateFrame("Frame", nil, host, "BackdropTemplate")
    banner:SetHeight(BANNER_H)
    banner:SetBackdrop(CastAheadWindow.FLAT)
    banner:SetBackdropColor(unpack(T.panel))
    banner:SetBackdropBorderColor(unpack(T.gold))
    banner.status = banner:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    banner.status:SetPoint("TOPLEFT", banner, "TOPLEFT", 10, -8)
    banner.hint = banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    banner.hint:SetPoint("LEFT", banner.status, "RIGHT", 12, 0)
    banner.hint:SetTextColor(unpack(T.muted))
    banner.hint:SetText("The list below shows what you would get.")
    local changed = key == "raidSaves" and CastAheadOptions.RaidSavesChanged or CastAheadOptions.SavesSwitchChanged
    local turnOn = CastAheadWindow.Button(banner, BANNER_BUTTONS[key], 190)
    turnOn:SetPoint("BOTTOMLEFT", banner, "BOTTOMLEFT", 10, 6)
    turnOn:SetScript("OnClick", function()
        CastAheadOptions.SetSwitch(key, true)
        changed()
    end)
    local wasOff = false
    function banner.Paint(callsOn)
        wasOff = wasOff or not callsOn
        banner:SetShown(wasOff)
        banner.status:SetText(callsOn and onText or offText)
        banner.hint:SetShown(not callsOn)
        turnOn:SetShown(not callsOn)
        return wasOff and BANNER_H + GAP or 0
    end
    function banner.Reset() wasOff = false end
    return banner
end

-- One Guide page: every hit of the picked place with its call, under the class and spec bar.
-- `itemsFor` returns the items (see Saves.lua), `notes` the lines under the table.
local function GuidePage(itemsFor, callsOn, key, offText, health, notes)
    local host, side, tbl, banner, header, more, foot
    local rows, top, laidOut, showSkips = {}, 0, nil, false
    local function Refresh()
        if not (host and host:IsVisible()) then return end
        if not CastAheadSaves then
            banner:Hide()
            CastAheadWindow.SetFooter(RESTART)
            return
        end
        local y = top + banner.Paint(callsOn())
        local width = math.max(MIN_STACKED, (host:GetWidth() or 0) - 4)
        local columns = Columns(width)
        local shown, skips, hits = {}, 0, 0
        for _, item in ipairs(itemsFor()) do
            if item.kind == "skip" then skips = skips + 1 end
            if item.kind == "hit" then hits = hits + 1 end
            if item.kind ~= "skip" or showSkips then shown[#shown + 1] = item end
        end
        more:SetShown(skips > 0)
        if skips > 0 then
            more:SetText((showSkips and "Hide " or "Show ") .. skips .. " without a call")
            more:ClearAllPoints()
            more:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -y)
            y = y + more:GetHeight() + 8
        end
        side:SetPoint("TOPLEFT", host, "TOPLEFT", 4, -y)
        side:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, -y)
        tbl:SetWidth(width)
        for name, label in pairs(header) do
            local column = columns[name]
            label:SetShown(column ~= nil)
            if column then
                label:ClearAllPoints()
                label:SetPoint("TOPLEFT", tbl, "TOPLEFT", column[1], 0)
                label:SetWidth(column[2])
            end
        end
        local tall = HEADER_HEIGHT + 2
        for i = 1, math.max(#shown, #rows) do
            rows[i] = rows[i] or CreateRow(tbl)
            local row, item = rows[i], shown[i]
            row:SetShown(item ~= nil)
            if item then
                row:SetPoint("TOPLEFT", tbl, "TOPLEFT", 0, -tall)
                row:SetWidth(width)
                local height = PaintRow(row, item, width, columns)
                row:SetHeight(height)
                tall = tall + height
            else
                row.item = nil
            end
        end
        tbl:SetHeight(tall)
        side:SetHeight(tall)
        foot:SetText(table.concat(notes(), "\n"))
        foot:SetPoint("TOPLEFT", host, "TOPLEFT", 4, -(y + tall + 14))
        foot:SetWidth(math.max((host:GetWidth() or 0) - 8, 1))
        host:SetHeight(y + tall + 14 + foot:GetStringHeight() + 8)

        local S = CastAheadSaves
        local role = S.ViewRole()
        local line = "No specialization role - pick a spec to see your defensives."
        if role then
            line = "Role: " .. (ROLE_NAMES[role] or role) .. (S.ViewSpecID() == S.SpecID() and "." or " - another spec's list, cooldowns not shown.")
            if hits == 0 then line = "Nothing here calls a defensive for this role. " .. line end
        end
        CastAheadWindow.SetFooter(line)
        CastAheadWindow.SideHint(side, tbl)
        CastAheadWindow.PaintSpecBars()
    end
    local function Build(h)
        host = h
        top = CastAheadWindow.SpecBar(host, 0, 0, function() CastAheadUI.RefreshSaves() end) + 6
        banner = Banner(host, key, offText, BANNER_ON)
        CastAheadWindow.Pin(host, banner, "TOPLEFT", host, "TOPLEFT", 0, -top)
        CastAheadWindow.Pin(host, banner, "TOPRIGHT", host, "TOPRIGHT", 0, -top)
        more = CastAheadWindow.Button(host, "", 170)
        more:Hide()
        more:SetScript("OnClick", function()
            showSkips = not showSkips
            Refresh()
        end)
        host:SetScript("OnShow", banner.Reset)
        side, tbl = CastAheadWindow.SideScroll(host, top)
        header = {}
        for name, label in pairs({ hit = "Hit", press = "Press", when = "When", health = health }) do
            header[name] = Text(tbl)
            header[name]:SetText(MUTED .. label .. "|r")
            header[name]:SetWordWrap(false)
        end
        header.health:SetJustifyH("RIGHT")
        local rule = tbl:CreateTexture(nil, "ARTWORK")
        rule:SetPoint("TOPLEFT", tbl, "TOPLEFT", 0, -HEADER_HEIGHT)
        rule:SetPoint("TOPRIGHT", tbl, "TOPRIGHT", 0, -HEADER_HEIGHT)
        rule:SetHeight(1)
        rule:SetColorTexture(1, 1, 1, 0.25)
        foot = Text(host)
        foot:SetSpacing(3)
        foot:SetTextColor(unpack(CastAheadWindow.THEME.muted))
        host:HookScript("OnSizeChanged", function(_, width)
            if width == laidOut then return end
            laidOut = width
            Refresh()
        end)
    end
    return Build, Refresh
end

local BuildGuide, RefreshGuide = GuidePage(function() return CastAheadSaves.Guide(CastAheadWindow.Dungeon()) end,
    function() return CastAheadConfig.DungeonSaves() end, "saveCalls", "Defensive calls are off.", "Health at +20",
    function()
        return { CastAheadSaves.EP_NOTE, CastAheadConfig.BurstCalls() and CastAheadSaves.BURST_CAVEAT or nil }
    end)
local BuildRaidGuide, RefreshRaidGuide = GuidePage(function() return CastAheadSaves.RaidGuide(CastAheadWindow.RaidDifficulty(), CastAheadWindow.Season()) end,
    function() return CastAheadConfig.RaidSaves() end, "raidSaves", "Raid defensive calls are off.", "Health in 8 s",
    function() return { CastAheadSaves.RAID_EP_NOTE, CastAheadSaves.RAID_CAVEAT } end)

function CastAheadUI.RefreshSaves()
    RefreshGuide()
    RefreshRaidGuide()
end

CastAheadWindow.Register("Guide", "Dungeon", BuildGuide, RefreshGuide, "Casts")
CastAheadWindow.Register("RaidGuide", "Raid", BuildRaidGuide, RefreshRaidGuide, nil, nil, "Guide")
