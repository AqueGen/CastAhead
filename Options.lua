-- Copyright (c) 2026 AqueGen. All rights reserved. See LICENSE.
CastAheadOptions = {}

CastAheadOptions.TABS = { "General", "Sounds", "Defensives", "RaidFeatures", "Development", "Report" }
local panels = {}
local T = CastAheadWindow.THEME
local UI = CastAheadWindow.UI
local COL_W, COL_GAP, COL_X = 250, 8, 8
local SLIDER_W = COL_W - 40
local ZONE_MIN, ZONE_MAX, BOX_PAD = 260, 380, 10

local function Layout(panel)
    local contentW = panel:GetWidth() - 2 * COL_X
    local layout = UI.PreviewLayout(contentW, COL_W, ZONE_MIN, ZONE_MAX)
    layout.split = panel.pictures and layout.mode == "side" or false
    if not layout.split then layout.columnW = contentW end
    return layout
end

local function ColumnW(panel) return panel.columnW or COL_W end

local function Column(panel, fn)
    panel.columnFns = panel.columnFns or {}
    table.insert(panel.columnFns, fn)
    fn(ColumnW(panel))
end

local function PlaceGroup(panel, g, y, layout)
    g:ClearAllPoints()
    g:SetPoint("TOPLEFT", panel, "TOPLEFT", COL_X, -y)
    if layout.split then g:SetWidth(layout.columnW) else g:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -COL_X, -y) end
    if g.preview then
        g.preview:SetShown(layout.split)
        if layout.split then g.preview:SetWidth(layout.zoneW) end
    end
end

-- Shown groups stack in one column; a hidden one leaves no gap.
function CastAheadOptions.RelayoutGroups(panel)
    CastAheadWindow.Repin(panel)
    local top = panel.flowTop or 6
    if type(top) == "function" then top = top() end
    local y, layout = 0, Layout(panel)
    for _, g in ipairs(panel.groups) do
        if g:IsShown() then
            local pad = g.flowPad or 0
            PlaceGroup(panel, g, top + y + pad, layout)
            y = y + pad + g:GetHeight() + COL_GAP
        end
    end
    local total = math.max(y - COL_GAP, 0)
    panel:SetHeight(top + total + (panel.flowBottom and panel.flowBottom(top + total) or 0) + 12)
end

-- Forward declarations: Build calls these, and Lua resolves a local by
-- what it holds at call time, so they must exist as upvalues before it runs.
local BuildGeneral, BuildSounds, BuildDefensives, BuildRaidFeatures, BuildDevelopment, BuildReport
-- Widgets are painted once, when a panel is first built, but storage can
-- change behind their back: the /ca anchor|grow|offset|center slash commands
-- and the setup mode all write it. Every widget that displays stored state
-- registers a closure here that re-reads it; showing a panel runs the lot.
local refreshers = {}

-- Every stored number is edited the same way - a caption that reads back the
-- value, a slider under it, and a refresher so a slash command changing the
-- same setting is reflected here. `spec` carries min/max/step, the caption
-- text and what to do after a change.
local function BuildSlider(panel, spec)
    local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint(unpack(spec.point))
    local slider = UI.Slider(panel, spec.width or SLIDER_W)
    slider:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 6, -8)
    for point, text in pairs({ LEFT = spec.low or tostring(spec.min), RIGHT = spec.high or tostring(spec.max) }) do
        local edge = slider:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        edge:SetPoint("TOP", slider.track, "BOTTOM" .. point, 0, -11)
        edge:SetTextColor(unpack(T.muted))
        edge:SetText(text)
    end

    local function read()
        return spec.read and spec.read()
            or CastAheadConfig.Number(spec.key, spec.default, spec.min, spec.max)
    end
    local function paint(value)
        label:SetText(spec.caption(value))
    end
    local function show(value)
        slider:SetValue(value, true)
        paint(slider:GetValue())
    end
    slider:Setup(spec.min, spec.max, spec.step or 1)
    show(read())
    slider.onChange = function(value)
        if spec.write then spec.write(value) else CastAheadConfig.Set(spec.key, value) end
        paint(value)
        if spec.after then spec.after(value) end
    end
    table.insert(refreshers, function() show(read()) end)
    slider.Repaint = function() show(read()) end
    return slider, label
end
CastAheadOptions.BuildSlider = BuildSlider

local function Refresh()
    for _, refresh in ipairs(refreshers) do refresh() end
end
CastAheadOptions.Refresh = Refresh

local function Redraw()
    if CastAheadCore and CastAheadCore.Reapply then CastAheadCore.Reapply() end
end

local function OutputChanged()
    Redraw()
    if CastAheadSetup and CastAheadSetup.OutputsChanged then CastAheadSetup.OutputsChanged() end
end

local function SaveRefresh()
    if CastAheadSaves then CastAheadSaves.Refresh() end
end

local function RedrawAndSaves()
    Redraw()
    SaveRefresh()
end

function CastAheadOptions.SavesSwitchChanged()
    if CastAheadCore and CastAheadCore.ForgetSamples then CastAheadCore.ForgetSamples() end
    SaveRefresh()
    CastAheadOptions.RefreshDefensives()
    if CastAheadUI and CastAheadUI.RefreshTabs then CastAheadUI.RefreshTabs() end
    if CastAheadUI and CastAheadUI.RefreshSaves then CastAheadUI.RefreshSaves() end
    Refresh()
end

function CastAheadOptions.RaidSavesChanged()
    CastAheadOptions.SavesSwitchChanged()
    local inRaid = GetInstanceInfo and select(2, GetInstanceInfo()) == "raid"
    if not CastAheadConfig.RaidSaves() and inRaid and CastAheadSaves then
        CastAheadSaves.CancelPrefix("dbm:")
        CastAheadSaves.CancelPrefix("bw:")
    end
    Redraw()
end

-- Every switch the General page offers, with the group it belongs to. The
-- page used to be one flat column of checkboxes plus a pile of sliders on the
-- right, and nothing said which slider went with which switch - the centre
-- call's size sat next to the nameplate anchor.
--
-- `defaultOff` marks the ones that are off until asked for; everything else
-- follows the storage convention, where nil means on.
local SWITCHES = {
    importantOnly = { label = "Important casts only",
        tip = "Show, speak and time only the casts marked Important on the Casts page - the hand-picked set that needs a reaction." },
    roleFilter = { label = "My role only",
        tip = "Hide calls this character cannot act on: dispels you do not have, tank busters for tanks and healers." },
    nameplates = { label = "Show icons on nameplates",
        tip = "Countdown icons next to enemy nameplates." },
    centerText = { label = "Show the centre call",
        tip = "The response in words, big, near the middle of the screen while an important cast goes out." },
    timeline = { label = "Feed the Blizzard timeline",
        tip = "Feed confident predictions to the game's own encounter timeline." },
    bigwigsBars = { label = "Show in BigWigs bars",
        tip = "When BigWigs hides the game's timeline, show the predictions as BigWigs bars. A BigWigs update may break this." },
    sound = { label = "Sound",
        tip = "Master switch for everything the addon plays." },
    kickFocusOnly = { label = "Kick calls only for my focus", defaultOff = true },
    fixedSpacing = { label = "Fixed spacing", defaultOff = true,
        tip = "Space icons evenly, whatever the word length. Two long words side by side may overlap." },
    fullLabels = { label = "Full labels", defaultOff = true,
        tip = "Write long calls in full under the icon: TANKBUSTER, not BUSTER." },
    auraClearance = { label = "Make room for nameplate auras",
        tip = "Move the icons out by one aura icon when Platynator, EllesmereUI Nameplates or Plater draws auras on the same side." },
    devMode = { label = "Development mode", defaultOff = true,
        tip = "Starts recording data that helps improve the addon (Record everything, on by default)." },
    recordAll = { label = "Record everything",
        tip = "Records dungeon logs and a journal of up to 12 keys. Asks you to reload when full. No player names." },
    saveCalls = { label = "Defensive calls in dungeons", defaultOff = true,
        tip = "In dungeons and the open world, call a defensive ahead of damage that needs one, and show your button for it in the centre. Raids have their own switch." },
    bossAdapter = { label = "Boss calls from DBM / BigWigs",
        tip = "Also call defensives for boss abilities announced by DBM or BigWigs." },
    raidMode = { label = "Raid (experimental)", defaultOff = true,
        tip = "Off, no raid feature runs and the Raid section leaves the menu. Each feature keeps its own setting." },
    raidSaves = { label = "Defensive calls in raids", defaultOff = true,
        tip = "In raids, call a defensive for a dangerous boss debuff on you, timed to when its damage hits in top-player fights. Does not need the dungeon switch." },
    burstCalls = { label = "Burst windows", defaultOff = true,
        tip = "Says \"burst now\" when a boss phase worth bursting starts. Silent on other bosses." },
    showMarkPanel = { label = "Mark panel", defaultOff = true,
        tip = "Also opens the report. Only while recording. The key bindings and /ca mark work without it." },
}
CastAheadOptions.Switches = SWITCHES

local function SwitchOn(key)
    if SWITCHES[key].defaultOff then return CastAheadConfig.Get(key) == true end
    return CastAheadConfig.Enabled(key)
end

local function SetSwitch(key, on)
    if SWITCHES[key].defaultOff then
        CastAheadConfig.Set(key, on and true or false)
    else
        CastAheadConfig.SetEnabled(key, on)
    end
end
CastAheadOptions.SetSwitch = SetSwitch

-- `free` keeps the group out of the column flow, for one the caller places itself.
-- No `title` leaves the heading to the caller, who puts a switch there.
local function BuildGroup(panel, title, height, free)
    local box = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    box:SetFrameLevel(panel:GetFrameLevel())
    box:SetSize(COL_W, height)
    if not free then table.insert(panel.groups, box) end
    if title then
        box.title = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        box.title:SetPoint("TOPLEFT", box, "TOPLEFT", 10, -8)
        box.title:SetText(title)
    end
    UI.PaintGroup(box, box.title)
    return box
end
CastAheadOptions.BuildGroup = BuildGroup

-- Greys every texture under a frame, keeping in `saved` what each one had,
-- so a picture that greys an icon on purpose gets it back when turned on.
local function Grey(frame, saved)
    for _, region in ipairs({ frame:GetRegions() }) do
        if region.SetDesaturated then
            if saved[region] == nil then
                saved[region] = region.IsDesaturated and region:IsDesaturated() or false
            end
            region:SetDesaturated(true)
        end
    end
    for _, child in ipairs({ frame:GetChildren() }) do Grey(child, saved) end
end

local function Ungrey(saved)
    for region, was in pairs(saved) do region:SetDesaturated(was) end
    wipe(saved)
end

-- A picture box right of the group, as tall as it: a live picture beside
-- each control it shows, top to bottom in the order they are added. The
-- group grows when they need more height
-- than its controls; the stage is the only code that sets a staged group's
-- height, and a group that sizes its controls at runtime hands that height
-- to `stage.Fit`.
local function BuildStage(panel, group)
    local stage, items = {}, {}
    local controlsHeight = group:GetHeight()
    group.stage = stage

    local function Box()
        if group.preview then return group.preview end
        local box = CreateFrame("Frame", nil, group, "BackdropTemplate")
        box:SetPoint("TOPLEFT", group, "TOPRIGHT", UI.GAP, 0)
        box:SetPoint("BOTTOMLEFT", group, "BOTTOMRIGHT", UI.GAP, 0)
        UI.PaintGroup(box)
        box:SetScript("OnSizeChanged", stage.Paint)
        group.preview, panel.pictures = box, true
        return box
    end

    local function Muted(text)
        local fs = Box():CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetJustifyH("LEFT")
        fs:SetTextColor(unpack(T.muted))
        fs:SetText(text)
        return fs
    end

    -- `spec.build(canvas)` makes the frames once, `spec.paint(canvas, on)`
    -- draws the current settings and returns the drawn size, `spec.on()` says
    -- whether the feature is on, `spec.off` (text, or a function returning it)
    -- names what is off, `spec.scale(canvas)` caps the picture's scale. While off the
    -- stage dims the canvas, or only the frames `spec.dimmed(canvas)` lists, and
    -- desaturates their textures; colour fills are
    -- not greyed by that, so paint greys those itself when `on` is false.
    function stage.Picture(control, spec)
        local canvas = CreateFrame("Frame", nil, Box())
        spec.build(canvas)
        items[#items + 1] = { control = control, canvas = canvas, spec = spec, off = Muted(""), saved = {} }
    end

    -- Offsets are measured from the group's top edge, as SetPoint takes them.
    function stage.Paint()
        local layout = Layout(panel)
        local width, wide = layout.zoneW, layout.split
        local top = group:GetTop()
        local floor, need = -8, 0
        for _, item in ipairs(items) do
            local ctop, cbottom = item.control:GetTop(), item.control:GetBottom()
            local known = top and ctop and cbottom
            if not wide then
                item.canvas:Hide()
                item.off:SetShown(false)
            else
                local canvas, on = item.canvas, item.spec.on()
                if on then Ungrey(item.saved) end
                local w, h = item.spec.paint(canvas, on)
                canvas:SetAlpha(1)
                for _, f in ipairs(item.spec.dimmed and item.spec.dimmed(canvas) or { canvas }) do
                    if not on then Grey(f, item.saved) end
                    f:SetAlpha(on and 1 or 0.35)
                end
                local most = item.spec.scale and item.spec.scale(canvas) or 1
                local scale = w > 0 and math.min(most, (width - 2 * BOX_PAD) / w) or most
                local tall = h * scale
                local mid = known and (ctop + cbottom) / 2 - top or -36
                local y = math.min(mid + tall / 2, floor)
                canvas:SetScale(scale)
                canvas:ClearAllPoints()
                canvas:SetPoint("TOPLEFT", group.preview, "TOPLEFT", BOX_PAD / scale, y / scale)
                canvas:Show()
                -- The line's room is kept while on, so the group keeps its shape.
                local off = item.spec.off
                item.off:SetText(type(off) == "function" and off() or off)
                item.off:ClearAllPoints()
                item.off:SetPoint("TOPLEFT", group.preview, "TOPLEFT", BOX_PAD, y - tall - 4)
                item.off:SetShown(not on)
                floor = y - tall - 4 - item.off:GetStringHeight() - 6
                need = math.max(need, 4 - floor)
            end
        end
        local height = math.max(controlsHeight, need)
        if math.abs(group:GetHeight() - height) > 0.5 then
            group:SetHeight(height)
            panel:Relayout()
        end
        return need
    end

    function stage.Fit(height)
        controlsHeight = height
        return stage.Paint()
    end

    group:HookScript("OnSizeChanged", stage.Paint)
    table.insert(refreshers, stage.Paint)
    return stage
end
CastAheadOptions.BuildStage = BuildStage

-- A sentence under `control` in the control column. The next control of the
-- group anchors under the note, and a group that fits its controls counts it.
local function Note(panel, control, text)
    local note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetJustifyH("LEFT")
    note:SetTextColor(unpack(T.muted))
    note:SetWordWrap(true)
    Column(panel, function(w) note:SetWidth(w - 20) end)
    note:SetPoint("TOPLEFT", control, "BOTTOMLEFT", 0, -2)
    note:SetText(text)
    return note
end
CastAheadOptions.Note = Note

local OFF_GREY = { 0.5, 0.5, 0.5 }

-- Paints one sample call on `bar` and returns the room it takes with its
-- label: width, height.
local function PaintSample(bar, key, row)
    local size = CastAheadCore.PaintPreviewBar(bar, key, row)
    return math.max(size, bar.label:GetStringWidth() or 0), size + 1 + math.max(bar.label:GetStringHeight() or 0, 10)
end

-- Greys a sample bar a filter removes; the next paint brings its colours back.
local function DimSample(bar, dim)
    bar:SetAlpha(dim and 0.35 or 1)
    bar.icon:SetDesaturated(dim)
    if dim then
        bar.label:SetTextColor(unpack(OFF_GREY))
        bar.border:SetColorTexture(unpack(OFF_GREY))
    end
end

-- The centre call picture: a block of its own painted by the real centre
-- code, and an optional caption under it while `caption()` returns one.
local function CenterPicture(key, on, off, caption)
    return {
        build = function(canvas)
            canvas.block = CastAheadCore.BuildCenterBlock(canvas)
            if caption then canvas.caption = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall") end
        end,
        paint = function(canvas, isOn)
            local w, h = CastAheadCore.PaintCenterPreview(canvas.block, { key })
            if not isOn then canvas.block.lines[1].text:SetTextColor(unpack(OFF_GREY)) end
            local text = caption and caption()
            if canvas.caption then
                canvas.caption:SetText(text or "")
                canvas.caption:SetShown(text ~= nil)
                if text then w = math.max(w, canvas.caption:GetStringWidth()) end
                canvas.caption:ClearAllPoints()
                canvas.caption:SetPoint("TOP", canvas, "TOPLEFT", w / 2, -h - 2)
                if text then h = h + 2 + canvas.caption:GetStringHeight() end
            end
            canvas.block:ClearAllPoints()
            canvas.block:SetPoint("TOP", canvas, "TOPLEFT", w / 2, 0)
            canvas:SetSize(w, h)
            return w, h
        end,
        on = on,
        off = off,
    }
end

-- A feature's call picture: the centre call drawn small, one call line 30 tall.
local function SmallCenterPicture(...)
    local spec = CenterPicture(...)
    spec.scale = function(canvas) return 30 / canvas.block.lines[1]:GetHeight() end
    return spec
end

local STRIP_W, STRIP_SCALE = 160, 15

-- An early warning as a strip: the cast at the right end, the warning
-- `read()` seconds before it on a 15 s scale. Off at 0, or while `on()` is
-- false, which the off line names with `blocked`.
local function WarningStrip(read, on, blocked)
    return {
        build = function(canvas)
            canvas.line = canvas:CreateTexture(nil, "ARTWORK")
            canvas.line:SetSize(STRIP_W, 2)
            canvas.line:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, -8)
            canvas.cast = canvas:CreateTexture(nil, "OVERLAY")
            canvas.cast:SetSize(6, 14)
            canvas.cast:SetPoint("TOPRIGHT", canvas, "TOPLEFT", STRIP_W, -2)
            canvas.tick = canvas:CreateTexture(nil, "OVERLAY")
            canvas.tick:SetSize(2, 12)
            canvas.caption = canvas:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            canvas.caption:SetPoint("TOPLEFT", canvas, "TOPLEFT", 0, -20)
        end,
        paint = function(canvas, isOn)
            local value = math.min(read(), STRIP_SCALE)
            canvas.line:SetShown(value > 0)
            canvas.cast:SetShown(value > 0)
            canvas.line:SetColorTexture(unpack(T.muted))
            if isOn then
                canvas.cast:SetColorTexture(1, 0.2, 0.2)
                canvas.tick:SetColorTexture(unpack(T.gold))
            else
                canvas.cast:SetColorTexture(unpack(OFF_GREY))
                canvas.tick:SetColorTexture(unpack(OFF_GREY))
            end
            canvas.tick:ClearAllPoints()
            canvas.tick:SetPoint("TOP", canvas, "TOPLEFT", STRIP_W * (1 - value / STRIP_SCALE), -3)
            canvas.tick:SetShown(value > 0)
            canvas.caption:SetText(value > 0 and string.format("warning %ds before", value) or "")
            local h = value > 0 and 34 or 1
            canvas:SetSize(STRIP_W, h)
            return STRIP_W, h
        end,
        on = function() return read() > 0 and (not on or on()) end,
        off = function()
            if read() > 0 and on and not on() then return blocked end
            return "Off - no early warning"
        end,
    }
end

-- One switch, placed against whatever the caller anchors it to.
local function BuildSwitch(panel, key, point, onClick, label)
    local option = SWITCHES[key]
    label = label or option.label
    local box = UI.Checkbox(panel)
    box:SetPoint(unpack(point))
    box.text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    box.text:SetPoint("LEFT", box, "RIGHT", 2, 0)
    box.text:SetText(label)
    box:SetHitRectInsets(0, -(box.text:GetStringWidth() + 6), 0, 0)
    box:SetChecked(SwitchOn(key))
    box:SetScript("OnClick", function(self)
        local on = self:GetChecked() and true or false
        SetSwitch(key, on)
        if onClick then onClick(on) else Redraw() end
    end)
    box:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(label, 1, 1, 1)
        if option.tip then GameTooltip:AddLine(option.tip, nil, nil, nil, true) end
        GameTooltip:Show()
    end)
    box:SetScript("OnLeave", GameTooltip_Hide)
    table.insert(refreshers, function() box:SetChecked(SwitchOn(key)) end)
    return box
end
CastAheadOptions.BuildSwitch = BuildSwitch

local function Choices(names)
    local out = {}
    for i, name in ipairs(names) do out[i] = { text = name, value = name } end
    return out
end

local function BuildPlacement(panel, point)
    local anchorLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    anchorLabel:SetPoint(unpack(point))
    anchorLabel:SetText("Side")

    local square = CreateFrame("Frame", nil, panel, "BackdropTemplate")
    square:SetSize(58, 58)
    square:SetPoint("TOPLEFT", anchorLabel, "BOTTOMLEFT", 4, -6)
    square:SetBackdrop(UI.FLAT)
    square:SetBackdropColor(unpack(T.bg))
    square:SetBackdropBorderColor(unpack(T.border))
    local grid = {
        { "topleft", "top", "topright" },
        { "left", "center", "right" },
        { "bottomleft", "bottom", "bottomright" },
    }
    local current = CastAheadConfig.Get("anchor") or "left"
    local dots = {}
    for row = 1, 3 do
        for column = 1, 3 do
            local side = grid[row][column]
            local dot = CreateFrame("CheckButton", nil, square, "UIRadioButtonTemplate")
            dot:SetPoint("TOPLEFT", square, "TOPLEFT", 4 + (column - 1) * 18, -(4 + (row - 1) * 18))
            dot:SetChecked(side == current)
            dot:SetScript("OnClick", function()
                CastAheadUI.SetAnchor(side)
                for _, other in ipairs({ square:GetChildren() }) do other:SetChecked(false) end
                dot:SetChecked(true)
            end)
            dots[side] = dot
        end
    end
    table.insert(refreshers, function()
        local side = CastAheadConfig.Get("anchor") or "left"
        for dotSide, dot in pairs(dots) do dot:SetChecked(dotSide == side) end
    end)

    local growLabel = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    growLabel:SetPoint("TOPLEFT", square, "TOPRIGHT", 16, -2)
    growLabel:SetText("Grow")
    local growDropdown = UI.Dropdown(panel, Choices({ "auto", "left", "down", "right", "up" }), 110, 24, CastAheadUI.SetGrowth)
    growDropdown:SetPoint("TOPLEFT", growLabel, "BOTTOMLEFT", 0, -4)
    table.insert(refreshers, function() growDropdown:Select(CastAheadConfig.Get("grow") or "auto") end)
    return square, growDropdown
end
CastAheadOptions.BuildPlacement = BuildPlacement

local function BuildStrata(panel, point)
    local strataDropdown = UI.Dropdown(panel, Choices(CastAheadConfig.STRATA), 150, 24, function(name)
        CastAheadConfig.Set("strata", name ~= CastAheadConfig.STRATA_DEFAULT and name or nil)
        Redraw()
    end)
    strataDropdown:SetPoint(unpack(point))
    table.insert(refreshers, function() strataDropdown:Select(CastAheadConfig.Strata()) end)
    strataDropdown:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Layer", 1, 1, 1)
        GameTooltip:AddLine("Which layer the icons draw on. BACKGROUND sits above nameplates and under the rest of the UI, like a plate. Pick a higher layer to draw over your bars and frames, DIALOG or higher if your nameplate addon raises its plates.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    strataDropdown:SetScript("OnLeave", GameTooltip_Hide)
    return strataDropdown
end
CastAheadOptions.BuildStrata = BuildStrata

local BUILDERS

-- Each page is built once, inside the host the main window hands over for
-- it, and stays there. Moving one panel between hosts on every show left it
-- without a rect after its host had been hidden and shown again.
local function Build(host, name)
    local panel = CreateFrame("Frame", nil, host)
    panel:SetPoint("TOPLEFT", host, "TOPLEFT")
    panel:SetPoint("TOPRIGHT", host, "TOPRIGHT")
    panel.groups = {}
    panel.Relayout = function(self)
        local w = Layout(self).columnW
        if w > 0 and w ~= self.columnW then
            self.columnW = w
            for _, fn in ipairs(self.columnFns or {}) do fn(w) end
            Refresh()
        end
        CastAheadOptions.RelayoutGroups(self)
        if self:IsVisible() then self:GetParent():SetHeight(self:GetHeight()) end
    end
    -- Width comes from the anchors and reads 0 until the next layout, so
    -- the flow has to run again once the panel has its real size.
    panel:SetScript("OnSizeChanged", function(self, width)
        if width > 0 then self:Relayout() end
    end)
    panels[name] = panel
    BUILDERS[name](panel)
    return panel
end

-- Every stateful widget is repainted first: the slash commands write the same
-- storage from outside, so what was drawn last time may be stale.
function CastAheadOptions.ShowPanel(host, name)
    local panel = panels[name] or Build(host, name)
    Refresh()
    panel:Relayout()
end

if StaticPopupDialogs then
    StaticPopupDialogs.CASTAHEAD_RESET_ALL = {
        text = "Reset every CastAhead setting, list and window position to a new install, then reload the UI? Recorded data stays.",
        button1 = YES or "Yes",
        button2 = NO or "No",
        OnAccept = function()
            CastAheadConfig.ResetAll()
            ReloadUI()
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

local function OnOff(on) return on and "on" or "off" end

local SOUND_ROWS = { "KICK", "CC", "TANK", "AOE", "DODGE", "FRONTAL", "TARGET", "DISPEL",
    "POISON", "CURSE", "MAGIC", "DISEASE", "BLEED", "SOOTHE", "PURGE", "SWITCH", "ADDS", "ALERT",
    "DEFENSIVE", "SOON", "BURST" }
local PLAY_MODES = { { text = "Voice", value = "voice" }, { text = "Game speech", value = "speech" }, { text = "Beep", value = "beep" } }
local PLAY_NAMES = {}
for _, mode in ipairs(PLAY_MODES) do PLAY_NAMES[mode.value] = mode.text end

local function SoundPick(key)
    local name = CastAheadDB and CastAheadDB.sounds and CastAheadDB.sounds[key]
    return name ~= "" and name or nil
end

local function OwnSounds()
    local n = 0
    for _, key in ipairs(SOUND_ROWS) do if SoundPick(key) then n = n + 1 end end
    return n
end

-- Groups in reading order: what is announced at all first, then the places
-- it is drawn. Each group carries its own on/off switch, so nothing has to be
-- traced across the page.
function BuildGeneral(panel)
    local setup = CastAheadWindow.Button(panel, "Size and position", 160)
    CastAheadWindow.Pin(panel, setup, "TOPLEFT", panel, "TOPLEFT", COL_X, -8)
    setup:SetScript("OnClick", function() CastAheadSetup.Enter() end)
    local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    CastAheadWindow.Pin(panel, hint, "LEFT", setup, "RIGHT", 12, 0)
    hint:SetTextColor(0.67, 0.67, 0.67)
    hint:SetJustifyH("LEFT")
    Column(panel, function(w) hint:SetWidth(w - 172) end)
    hint:SetText("Best done near training dummies, so the icons show on real nameplates.")
    local function PaintSetup(_, event)
        local fighting = event == "PLAYER_REGEN_DISABLED" or (event ~= "PLAYER_REGEN_ENABLED" and InCombatLockdown())
        setup:SetEnabled(not fighting)
    end
    setup:RegisterEvent("PLAYER_REGEN_DISABLED")
    setup:RegisterEvent("PLAYER_REGEN_ENABLED")
    setup:SetScript("OnEvent", PaintSetup)
    PaintSetup()
    table.insert(refreshers, PaintSetup)
    panel.flowTop = 40

    local what = BuildGroup(panel, "What to call out", 262)
    local whatStage = BuildStage(panel, what)
    local function Filtered()
        Redraw()
        whatStage.Paint()
    end
    local important = BuildSwitch(panel, "importantOnly",
        { "TOPLEFT", what, "TOPLEFT", 10, -26 }, Filtered)
    local role = BuildSwitch(panel, "roleFilter",
        { "TOPLEFT", important, "BOTTOMLEFT", 0, -4 }, Filtered)
    local focusOnly = BuildSwitch(panel, "kickFocusOnly", { "TOPLEFT", role, "BOTTOMLEFT", 0, -4 }, Filtered)
    local kickNote = Note(panel, focusOnly, "On: only your enemy focus gets kick calls. No focus, or a friendly or dead one: every mob gets them.")
    local timeline = BuildSwitch(panel, "timeline",
        { "TOPLEFT", kickNote, "BOTTOMLEFT", 0, -4 }, OutputChanged)
    local timelineNote = Note(panel, timeline, "Puts the predictions on the game's encounter timeline.")
    local PaintTimelineOff
    local bigwigs = BuildSwitch(panel, "bigwigsBars",
        { "TOPLEFT", timelineNote, "BOTTOMLEFT", 0, -4 }, function()
            OutputChanged()
            PaintTimelineOff()
        end)
    -- BigWigs turns the game's timeline off by default and leaves our entries
    -- out of its bars (DBM shows them as its own bars). A line appears only
    -- while the entries cannot be seen, and says what to do; the BigWigs
    -- switch only with BigWigs installed.
    local timelineOff = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    timelineOff:SetJustifyH("LEFT")
    timelineOff:SetTextColor(1, 0.5, 0.2)
    local lead, leadLabel = BuildSlider(panel, {
        key = "leadSeconds",
        default = CastAheadConfig.LEAD_DEFAULT,
        min = 0, max = CastAheadConfig.LEAD_MAX,
        low = "off", high = CastAheadConfig.LEAD_MAX .. "s",
        point = { "TOPLEFT", timelineOff, "BOTTOMLEFT", 2, -10 },
        caption = function(value)
            return value > 0
                and string.format("Early warning: %ds", value)
                or "Early warning: off"
        end,
        after = function() whatStage.Paint() end,
    })
    whatStage.Picture(important, {
        build = function(canvas)
            canvas.bars = {}
            for _, key in ipairs({ "KICK", "OTHER", "TANK" }) do canvas.bars[key] = CastAheadCore.NewBar(canvas) end
        end,
        paint = function(canvas)
            local x, h = 0, 0
            -- An important kick and a cast the filter drops, so Important casts only has something to remove.
            local rows = { KICK = CastAheadCore.SampleRowWhere("KICK", true) or { prio = "KICK" },
                           OTHER = CastAheadCore.SampleRowWhere(nil, false),
                           TANK = CastAheadCore.SampleRowWhere("TANK", true) or CastAheadCore.SampleDataRow("TANK")
                               or { prio = "TANK" } }
            canvas.bars.OTHER:SetShown(rows.OTHER ~= nil)
            for _, key in ipairs({ "KICK", "OTHER", "TANK" }) do
                local bar, row = canvas.bars[key], rows[key]
                if row then
                    local w, tall = PaintSample(bar, key, row)
                    bar:ClearAllPoints()
                    bar:SetPoint("TOPLEFT", canvas, "TOPLEFT", x + (w - bar._size) / 2, 0)
                    DimSample(bar, not CastAheadMatch.Shown(row))
                    x, h = x + w + 8, math.max(h, tall)
                end
            end
            canvas:SetSize(x - 8, h)
            return x - 8, h
        end,
        on = function() return true end,
        off = "",
    })
    whatStage.Picture(focusOnly, {
        build = function(canvas)
            canvas.kicks, canvas.plates, canvas.speakers = {}, {}, {}
            for i, name in ipairs({ "Focus", "Other mob" }) do
                local plate = CreateFrame("Frame", nil, canvas)
                plate:SetSize(70, 8)
                plate.health = plate:CreateTexture(nil, "ARTWORK")
                plate.health:SetAllPoints()
                plate.health:SetColorTexture(0.75, 0.12, 0.1)
                local label = plate:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                label:SetPoint("BOTTOMLEFT", plate, "TOPLEFT", 0, 2)
                label:SetText(name)
                local speaker = canvas:CreateTexture(nil, "ARTWORK")
                speaker:SetSize(14, 14)
                speaker:SetAtlas("chatframe-button-icon-speaker-on")
                speaker:SetPoint("LEFT", plate, "RIGHT", 4, 0)
                canvas.kicks[i], canvas.plates[i], canvas.speakers[i] = CastAheadCore.NewBar(canvas), plate, speaker
            end
            canvas.focus = canvas:CreateTexture(nil, "BACKGROUND")
            canvas.focus:SetPoint("TOPLEFT", canvas.plates[1], "TOPLEFT", -2, 2)
            canvas.focus:SetPoint("BOTTOMRIGHT", canvas.plates[1], "BOTTOMRIGHT", 2, -2)
            canvas.focus:SetColorTexture(unpack(T.gold))
        end,
        paint = function(canvas)
            local x, h = 0, 0
            for i = 1, 2 do
                local bar = canvas.kicks[i]
                local w, tall = PaintSample(bar, "KICK")
                bar:ClearAllPoints()
                bar:SetPoint("TOPLEFT", canvas, "TOPLEFT", x + (w - bar._size) / 2, 0)
                canvas.plates[i]:ClearAllPoints()
                canvas.plates[i]:SetPoint("LEFT", canvas, "TOPLEFT", x + w + 4, -bar._size / 2)
                x, h = x + w + 4 + 70 + 4 + 14 + 16, math.max(h, tall)
            end
            canvas.speakers[1]:Show()
            canvas.speakers[2]:SetShown(not SwitchOn("kickFocusOnly"))
            canvas:SetSize(x - 16, h)
            return x - 16, h
        end,
        on = function() return true end,
        off = "",
    })
    whatStage.Picture(lead, WarningStrip(CastAheadConfig.Lead))
    -- The box is as tall as what it holds: the warning line takes room only while it
    -- has something to say, and the slider moves up under the switches when it does not
    function PaintTimelineOff()
        local off = C_EncounterTimeline and C_EncounterTimeline.IsFeatureEnabled
            and not C_EncounterTimeline.IsFeatureEnabled()
        local bigWigs = type(BigWigsLoader) == "table"
        bigwigs:SetShown(bigWigs)
        local last = bigWigs and bigwigs or timelineNote
        local text
        if off and bigWigs and not CastAheadConfig.Enabled("bigwigsBars") then
            text = "BigWigs has the game's timeline off: tick Show in BigWigs bars, or turn on its Blizzard timeline."
        elseif off and not bigWigs then
            text = "The game's timeline is switched off."
        end
        timelineOff:ClearAllPoints()
        timelineOff:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 4, -2)
        timelineOff:SetWidth(ColumnW(panel) - 24)
        timelineOff:SetText(text or "")
        timelineOff:SetShown(text ~= nil)
        leadLabel:ClearAllPoints()
        leadLabel:SetPoint("TOPLEFT", text and timelineOff or last, "BOTTOMLEFT", text and 2 or 6, -10)
        local switches = bigWigs and 5 or 4
        whatStage.Fit(26 + switches * 26 + kickNote:GetStringHeight() + timelineNote:GetStringHeight() + 4
            + (text and timelineOff:GetStringHeight() + 2 or 0) + 92)
    end
    PaintTimelineOff()
    table.insert(refreshers, PaintTimelineOff)

    local audio = BuildGroup(panel, "Sound", 98)
    local sound = BuildSwitch(panel, "sound", { "TOPLEFT", audio, "TOPLEFT", 10, -26 }, RedrawAndSaves)
    local soundNote = Note(panel, sound, "Plays the call sound. Off silences the addon.")
    local soundTest = CastAheadWindow.Button(panel, "Test", 60)
    soundTest:SetPoint("TOPRIGHT", audio, "TOPRIGHT", -10, -26)
    soundTest:SetScript("OnClick", function() CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.KICK) end)
    local rule = Note(panel, soundNote, "")
    rule:SetPoint("TOPLEFT", soundNote, "BOTTOMLEFT", 0, -10)
    Column(panel, function(w) rule:SetWidth(w - 140) end)
    local openSounds = CastAheadWindow.Button(panel, "Open Sounds", 110)
    openSounds:SetPoint("RIGHT", audio, "RIGHT", -10, 0)
    openSounds:SetPoint("TOP", rule, "TOP", 0, 4)
    openSounds:SetScript("OnClick", function() CastAheadUI.ShowTab("Sounds") end)
    table.insert(refreshers, function()
        local own = OwnSounds()
        rule:SetText("Calls play: " .. PLAY_NAMES[CastAheadConfig.PlayMode()]
            .. (own > 0 and string.format(", %d with a sound of %s own", own, own == 1 and "its" or "their") or ""))
        audio:SetHeight(26 + sound:GetHeight() + 2 + soundNote:GetStringHeight() + 10 + math.max(rule:GetStringHeight(), 16) + 10)
    end)

    local plates = BuildGroup(panel, "Nameplate icons", 124)
    local platesStage = BuildStage(panel, plates)
    local platesOn = BuildSwitch(panel, "nameplates", { "TOPLEFT", plates, "TOPLEFT", 10, -26 }, function()
        OutputChanged()
        platesStage.Paint()
    end)
    local fullLabels = BuildSwitch(panel, "fullLabels", { "TOPLEFT", platesOn, "BOTTOMLEFT", 0, -4 }, function()
        Redraw()
        platesStage.Paint()
    end)
    BuildSwitch(panel, "auraClearance", { "TOPLEFT", fullLabels, "BOTTOMLEFT", 0, -4 }, function()
        CastAheadClearance.Invalidate()
        Redraw()
        platesStage.Paint()
    end)
    -- One aura icon of the nameplate addon's, beside the plate on our side.
    local AURA = 20
    local auraAt = {
        left = { "RIGHT", "LEFT", -2, 0 }, right = { "LEFT", "RIGHT", 2, 0 },
        top = { "BOTTOM", "TOP", 0, 2 }, bottom = { "TOP", "BOTTOM", 0, -2 },
    }
    platesStage.Picture(platesOn, {
        build = function(canvas)
            local plate = CreateFrame("Frame", nil, canvas)
            plate:SetSize(120, 10)
            canvas.health = plate:CreateTexture(nil, "ARTWORK")
            canvas.health:SetAllPoints()
            local name = plate:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            name:SetPoint("BOTTOM", plate, "TOP", 0, 2)
            name:SetText("Training Dummy")
            canvas.aura = plate:CreateTexture(nil, "ARTWORK")
            canvas.aura:SetSize(AURA, AURA)
            canvas.plate = plate
        end,
        paint = function(canvas)
            canvas.health:SetColorTexture(0.75, 0.12, 0.1)
            local side = CastAheadConfig.Get("anchor") or "left"
            local at = auraAt[side]
            local aura = at and CastAheadClearance.Hint(side, SWITCHES.auraClearance.label) ~= nil
            canvas.aura:ClearAllPoints()
            if aura then canvas.aura:SetPoint(at[1], canvas.plate, at[2], at[3], at[4]) end
            canvas.aura:SetColorTexture(1, 0.5, 0)
            canvas.aura:SetShown(aura)
            local clear = aura and CastAheadConfig.Enabled("auraClearance") and AURA + 2 or 0
            local w, h, x, y = CastAheadCore.PreviewRow(canvas, canvas.plate, clear)
            canvas.plate:ClearAllPoints()
            canvas.plate:SetPoint("BOTTOMLEFT", canvas, "BOTTOMLEFT", x, y)
            -- The name sits above the plate and may reach past the icons.
            h = math.max(h, y + 10 + 16)
            canvas:SetSize(w, h)
            return w, h
        end,
        on = function() return CastAheadConfig.Enabled("nameplates") end,
        dimmed = function(canvas) return canvas.previewBars end,
        off = "Off - no icons on nameplates",
    })

    local centre = BuildGroup(panel, "Centre call", 70)
    local centreStage = BuildStage(panel, centre)
    local centreOn = BuildSwitch(panel, "centerText", { "TOPLEFT", centre, "TOPLEFT", 10, -26 }, function()
        OutputChanged()
        centreStage.Paint()
    end)
    centreStage.Picture(centreOn, CenterPicture("KICK", CastAheadConfig.CenterText,
        "Off - no call in the middle of the screen"))

    local features = BuildGroup(panel, "Features", 78)
    for i, row in ipairs({
        { page = "Defensives", open = "Open Defensives", read = function() return "Defensive calls: " .. (CastAheadConfig.DungeonSaves() and "On" or "Off") end },
        { page = "RaidFeatures", open = "Open Raid", read = function()
            if not SwitchOn("raidMode") then return "Raid (experimental): Off" end
            return "Raid: defensive " .. OnOff(CastAheadConfig.RaidSaves()) .. ", burst " .. OnOff(CastAheadConfig.BurstCalls())
        end },
    }) do
        local text = features:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("TOPLEFT", features, "TOPLEFT", 10, -30 - (i - 1) * 24)
        local open = CastAheadWindow.Button(panel, row.open, 110)
        open:SetPoint("TOPRIGHT", features, "TOPRIGHT", -10, -26 - (i - 1) * 24)
        open:SetScript("OnClick", function() CastAheadUI.ShowTab(row.page) end)
        table.insert(refreshers, function() text:SetText(row.read()) end)
    end

    local extra = BuildGroup(panel, "Advanced", 97)
    local extraStage = BuildStage(panel, extra)
    local dev = BuildSwitch(panel, "devMode", { "TOPLEFT", extra, "TOPLEFT", 10, -26 }, function()
        if CastAheadCore and CastAheadCore.ApplyDevMode then CastAheadCore.ApplyDevMode() end
    end)
    local devNote = Note(panel, dev, "Adds the Development page. Changes no calls.")
    local resetAll = CastAheadWindow.Button(panel, "Reset all settings", 130)
    resetAll:SetPoint("TOPLEFT", devNote, "BOTTOMLEFT", 0, -26)
    local resetNote = Note(panel, resetAll, "Puts every setting back to a new install. Recorded data stays.")
    resetAll:SetScript("OnClick", function()
        if StaticPopup_Show then StaticPopup_Show("CASTAHEAD_RESET_ALL") end
    end)
    local function FitExtra()
        extraStage.Fit(26 + dev:GetHeight() + devNote:GetStringHeight() + 2 + 26 + resetAll:GetHeight()
            + resetNote:GetStringHeight() + 2 + 10)
    end
    table.insert(refreshers, FitExtra)
    FitExtra()

    local how = BuildGroup(panel, "Limits", 60)
    local howText = how:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    howText:SetJustifyH("LEFT")
    howText:SetTextColor(0.8, 0.8, 0.8)
    howText:SetSpacing(3)
    howText:SetPoint("TOPLEFT", how, "TOPLEFT", 10, -26)
    howText:SetPoint("RIGHT", how, "RIGHT", -10, 0)
    howText:SetText("- The addon is often silent on the first cast of a mob. It starts with the second cast.\n"
        .. "- If you always interrupt a mob, the addon may say nothing for that mob.\n"
        .. "- Some calls are wrong: about 5 to 8 calls in 100.")
    how:SetScript("OnSizeChanged", function(self)
        local height = 26 + howText:GetStringHeight() + 10
        if math.abs(self:GetHeight() - height) > 0.5 then
            self:SetHeight(height)
            panel:Relayout()
        end
    end)
end

local function DevButton(panel, label, width, point, command, tip)
    local button = CastAheadWindow.Button(panel, label, width)
    button:SetPoint(unpack(point))
    button:SetScript("OnClick", function()
        SlashCmdList.CASTAHEAD(type(command) == "function" and command() or command)
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(label, 1, 1, 1)
        GameTooltip:AddLine(tip, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", GameTooltip_Hide)
    return button
end

-- One switch records everything; the rest of the page only looks at it.
function BuildDevelopment(panel)
    local intro = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    CastAheadWindow.Pin(panel, intro, "TOPLEFT", panel, "TOPLEFT", COL_X, -6)
    intro:SetJustifyH("LEFT")
    intro:SetWordWrap(true)
    intro:SetText("|cffaaaaaaRecord everything: combat log in dungeons, key journal, enemy casts. Nothing on this page changes what the addon calls out.|r")
    panel:HookScript("OnSizeChanged", function(self, width)
        intro:SetWidth(math.max(width - 2 * COL_X, 1))
        if self:IsShown() then self:Relayout() end
    end)

    panel.flowTop = function() return 6 + intro:GetStringHeight() + 12 end
    local recording = BuildGroup(panel, "Recording", 100)
    local recordAll = BuildSwitch(panel, "recordAll", { "TOPLEFT", recording, "TOPLEFT", 10, -26 }, function()
        if CastAheadCore and CastAheadCore.ApplyDevMode then CastAheadCore.ApplyDevMode() end
    end)
    local recordNote = Note(panel, recordAll, "Copy the files off and clear the journal here when it asks.")
    local markPanel = BuildSwitch(panel, "showMarkPanel", { "TOPLEFT", recordNote, "BOTTOMLEFT", 0, -4 }, function()
        if CastAheadReport then CastAheadReport.Refresh() end
    end)
    local markNote = Note(panel, markPanel, "A panel to mark a wrong call while recording.")
    local recordingStage = BuildStage(panel, recording)
    local function FitRecording()
        recordingStage.Fit(26 + 2 * recordAll:GetHeight() + 4 + recordNote:GetStringHeight() + markNote:GetStringHeight()
            + 2 * 2 + 12)
    end
    table.insert(refreshers, FitRecording)
    FitRecording()

    local group = BuildGroup(panel, "Recorded enemy data", 62)
    local show = DevButton(panel, "Show", 70, { "TOPLEFT", group, "TOPLEFT", 16, -28 },
        "probe show", "Print which facts each unit API returned readable, secret or empty. /ca probe show")
    local sweep = DevButton(panel, "Sweep", 70, { "LEFT", show, "RIGHT", 4, 0 },
        "probe sweep", "Print every Unit* function that returned something readable. /ca probe sweep")
    DevButton(panel, "Clear", 60, { "LEFT", sweep, "RIGHT", 4, 0 },
        "probe clear", "Forget the collected probe results. /ca probe clear")

    local journal = BuildGroup(panel, "Key journal", 62)
    local count = DevButton(panel, "Count", 70, { "TOPLEFT", journal, "TOPLEFT", 16, -28 },
        "journal", "Print how many keys the journal holds. /ca journal")
    DevButton(panel, "Clear journal", 110, { "LEFT", count, "RIGHT", 4, 0 },
        "journal clear", "Empty the journal after you copied it off the disk; asks first. /ca journal clear")
end

local function IconLabel(icon, name)
    return icon and string.format("|T%s:16|t %s", icon, name) or name
end

local function EntryLabel(e)
    if type(e) == "number" then
        return IconLabel(C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(e),
            C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(e) or tostring(e))
    end
    local use = type(e) == "table" and e.use
    if not use then return tostring(e) end
    local item = CastAheadSaves.ItemFor(use)
    local name = item and C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
        or "|cff888888" .. (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(use) or tostring(use)) .. " (not in bags)|r"
    local icon = item and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item)
        or C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(use)
    return IconLabel(icon, name)
end

local LIST_MIN_ROWS, LIST_ROW_H, LIST_X = 4, 20, 16
local LIST_TOP = -48
local LIST_FOOT = 92

local function ListRows(store)
    local n = LIST_MIN_ROWS
    for _, key in ipairs(store.Keys()) do n = math.max(n, #store.EditList(key)) end
    return n
end

local function ListHeight(rows) return -LIST_TOP + rows * LIST_ROW_H + LIST_FOOT end

local listRefreshers = {}
function CastAheadOptions.RefreshDefensives()
    for _, refresh in ipairs(listRefreshers) do refresh() end
end

local addBoxes = {}
local function InsertLink(text)
    for _, box in ipairs(addBoxes) do
        if text and box:IsVisible() and box:HasFocus() then box:SetText(text) end
    end
end
if ChatFrameUtil and ChatFrameUtil.InsertLink then
    hooksecurefunc(ChatFrameUtil, "InsertLink", InsertLink)
elseif ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", InsertLink)
end

local function BuildButtonList(panel, store, key, title, emptyText)
    local group = BuildGroup(panel, title, ListHeight(LIST_MIN_ROWS))

    local function Remove(i)
        local list = {}
        for j, e in ipairs(store.EditList(key)) do
            if j ~= i then list[#list + 1] = e end
        end
        store.SetList(key, list)
        Refresh()
    end

    local rows = {}
    local function Row(i)
        if rows[i] then return rows[i] end
        local y = LIST_TOP - (i - 1) * LIST_ROW_H
        local text = group:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("TOPLEFT", group, "TOPLEFT", 12, y - 4)
        text:SetWidth(COL_W - 98)
        text:SetJustifyH("LEFT")
        text:SetWordWrap(false)
        local remove = CastAheadWindow.Button(group, "X", LIST_X)
        remove:SetHeight(LIST_X)
        remove:SetPoint("TOPRIGHT", group, "TOPLEFT", COL_W - 11, y - (LIST_ROW_H - LIST_X) / 2)
        remove:SetScript("OnClick", function() Remove(i) end)
        local function Arrow(dir, x, step, tip)
            local b = CreateFrame("Button", nil, group)
            b:SetSize(22, 22)
            b:SetPoint("TOPRIGHT", group, "TOPLEFT", COL_W + x, y + 1)
            local file = "Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-"
            b:SetNormalTexture(file .. "Up")
            b:SetPushedTexture(file .. "Down")
            b:SetDisabledTexture(file .. "Disabled")
            b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
            if dir == "Up" then
                for _, tex in ipairs({ b:GetNormalTexture(), b:GetPushedTexture(), b:GetDisabledTexture() }) do
                    tex:SetTexCoord(0, 1, 1, 0)
                end
            end
            b:SetScript("OnClick", function()
                store.Shift(key, i, step)
                Refresh()
            end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(tip, 1, 1, 1)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", GameTooltip_Hide)
            return b
        end
        local up = Arrow("Up", -54, -1, "Move up: called before the one above")
        local down = Arrow("Down", -31, 1, "Move down")
        rows[i] = { text = text, remove = remove, up = up, down = down }
        return rows[i]
    end

    local box = CreateFrame("EditBox", nil, group, "InputBoxTemplate")
    box:SetSize(COL_W - 96, 20)
    box:SetAutoFocus(false)
    addBoxes[#addBoxes + 1] = box
    local add = CastAheadWindow.Button(group, "Add", 56)
    add:SetPoint("LEFT", box, "RIGHT", 6, 0)
    local pick = UI.Dropdown(group, function()
        local out = {}
        for i, e in ipairs(store.Addable(key)) do out[i] = { text = EntryLabel(e), value = e } end
        return out
    end, COL_W - 28, 24, function(e)
        local copy = { unpack(store.EditList(key)) }
        copy[#copy + 1] = type(e) == "table" and { use = e.use } or e
        store.SetList(key, copy)
        Refresh()
        return false
    end)
    pick:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -6, -6)
    local reason = group:CreateFontString(nil, "OVERLAY", "GameFontRedSmall")
    reason:SetPoint("TOPLEFT", pick, "BOTTOMLEFT", 0, -6)
    reason:SetWidth(COL_W - 24)
    reason:SetJustifyH("LEFT")

    local function Submit()
        local list = store.EditList(key)
        local entry, why = store.ParseEntry(box:GetText(), list)
        if not entry then
            reason:SetText(why)
            return
        end
        local copy = { unpack(list) }
        copy[#copy + 1] = entry
        store.SetList(key, copy)
        box:SetText("")
        box:ClearFocus()
        Refresh()
    end
    add:SetScript("OnClick", Submit)
    box:SetScript("OnEnterPressed", Submit)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title, 1, 1, 1)
        GameTooltip:AddLine("A spell id or a spell name you know, an item id, or a shift-clicked spell or item link. An item is stored by its use effect, so any item in your bags with that effect counts.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    box:SetScript("OnLeave", GameTooltip_Hide)

    local function Paint()
        local list = store.EditList(key)
        local n = ListRows(store)
        for i = 1, math.max(#list, #rows, 1) do
            local row = Row(i)
            row.text:SetText(list[i] and EntryLabel(list[i]) or "")
            row.remove:SetShown(list[i] ~= nil)
            row.up:SetShown(list[i] ~= nil)
            row.down:SetShown(list[i] ~= nil)
            row.up:SetEnabled(i > 1)
            row.down:SetEnabled(list[i + 1] ~= nil)
        end
        if #list == 0 then
            rows[1].text:SetText("|cffaaaaaa" .. emptyText .. "|r")
        end
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", group, "TOPLEFT", 18, LIST_TOP - n * LIST_ROW_H - 6)
        group:SetHeight(ListHeight(n))
        panel:Relayout()
        reason:SetText("")
        local left = #store.Addable(key) > 0
        pick:SetPlaceholder(left and "Add from list" or "Nothing left to add")
        pick:SetEnabled(left)
    end
    table.insert(refreshers, Paint)
    table.insert(listRefreshers, Paint)
    return group
end

local DEFENSIVES_H, SPEC_BAR_PAD, OFF_ALPHA = 282, 34, 0.35
local REPORT_URL = "https://github.com/AqueGen/CastAhead/issues/new?template=report.yml"

local function CopyBox(parent, text, width)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(width, 20)
    box:SetAutoFocus(false)
    box:SetText(text)
    box:SetCursorPosition(0)
    box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    box:SetScript("OnTextChanged", function(self, typed)
        if typed then
            self:SetText(text)
            self:HighlightText()
        end
    end)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    return box
end

local function Caveat(parent, text, kind)
    local c = {}
    c.text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    c.text:SetJustifyH("LEFT")
    c.text:SetJustifyV("TOP")
    c.text:SetWordWrap(true)
    c.text:SetText("|cffd9a54aExperimental:|r |cffaaaaaa" .. text .. " Tell the author if anything is off.|r")
    c.button = CastAheadWindow.Button(parent, "Report", 70)
    c.button:SetScript("OnClick", function() CastAheadOptions.ShowReport(kind) end)
    function c.Place(x, y, width)
        c.text:ClearAllPoints()
        c.text:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
        c.text:SetWidth(width - 80)
        c.button:ClearAllPoints()
        c.button:SetPoint("TOPLEFT", c.text, "TOPLEFT", c.text:GetStringWidth() + 10, 4)
        return math.max(c.text:GetStringHeight(), 20)
    end
    function c.SetShown(on)
        c.text:SetShown(on)
        c.button:SetShown(on)
    end
    return c
end

-- A Test button at the right end of a feature's row shows that feature alone.
-- `on()` is the switch that the sample itself needs.
local function TestButton(panel, switch, indent, tip, on, run)
    local button = CastAheadWindow.Button(panel, "Test", 44)
    Column(panel, function(w) button:SetPoint("LEFT", switch, "LEFT", w - 10 - indent - 52, 0) end)
    button:SetScript("OnClick", function()
        if not run() then print("|cff33ff99CastAhead|r switch it on first, then press Test") end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Test", 1, 1, 1)
        GameTooltip:AddLine(on() and tip or "Switch it on first.", nil, nil, nil, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", GameTooltip_Hide)
    button:SetMotionScriptsWhileDisabled(true)
    local function Paint()
        button:SetEnabled(on())
        button:SetAlpha(on() and 1 or OFF_ALPHA)
    end
    table.insert(refreshers, Paint)
    Paint()
    return button
end

-- A section's header switch turns its feature on. While it is off the rest of
-- the section is dimmed and stays editable.
function BuildRaidFeatures(panel)
    local group = BuildGroup(panel, nil, 150)
    local stage = BuildStage(panel, group)
    local raid = BuildSwitch(panel, "raidMode", { "TOPLEFT", group, "TOPLEFT", 10, -6 }, CastAheadOptions.RaidSavesChanged)
    raid.text:SetTextColor(unpack(T.gold))
    local raidSaves = BuildSwitch(panel, "raidSaves", { "TOPLEFT", raid, "BOTTOMLEFT", 16, -4 }, CastAheadOptions.RaidSavesChanged)
    local savesLine = Note(panel, raidSaves, "Calls a defensive for a dangerous boss debuff on you.")
    local bursts = BuildSwitch(panel, "burstCalls", { "TOPLEFT", savesLine, "BOTTOMLEFT", 0, -4 }, CastAheadOptions.RaidSavesChanged)
    local burstLine = Note(panel, bursts, "Calls only bosses with a burst phase in the Guide, never the burst on the pull. Healers get their own phases for group cooldowns. "
        .. "Burst soon comes only before phases with a set time. Turned back on in a fight, some burst calls wait for the next boss.")
    Column(panel, function(w)
        savesLine:SetWidth(w - 36)
        burstLine:SetWidth(w - 36)
    end)
    local burstSoon, soonLabel = BuildSlider(panel, {
        key = "burstLeadSeconds",
        default = 0,
        min = 0, max = CastAheadConfig.BURST_LEAD_MAX,
        low = "off", high = CastAheadConfig.BURST_LEAD_MAX .. "s",
        point = { "TOPLEFT", burstLine, "BOTTOMLEFT", 6, -8 },
        width = COL_W - 80,
        caption = function(value)
            return value > 0 and string.format("Burst soon: %ds before", value) or "Burst soon: off"
        end,
        after = function() stage.Paint() end,
    })
    stage.Picture(bursts, SmallCenterPicture("BURST", CastAheadConfig.BurstCalls, "Off - no burst calls", function()
        local lead = CastAheadConfig.BurstLead()
        return lead > 0 and string.format("burst soon %ds before", lead) or nil
    end))
    TestButton(panel, bursts, 16, "A sample \"burst soon\", then \"burst now\" with its countdown.",
        CastAheadConfig.BurstCalls, function() return CastAheadCore.FeatureTest("burst") end)
    local function Paint()
        local alpha = SwitchOn("raidMode") and 1 or OFF_ALPHA
        for _, w in ipairs({ raidSaves, bursts, burstSoon, soonLabel, savesLine, burstLine }) do w:SetAlpha(alpha) end
        -- Three switch rows, two notes, the slider caption, the slider and its end labels.
        stage.Fit(6 + 3 * raid:GetHeight() + 2 * 4 + savesLine:GetStringHeight()
            + burstLine:GetStringHeight() + 2 * 2 + 8 + soonLabel:GetStringHeight() + 12 + burstSoon:GetHeight() + 14 + 10)
    end
    table.insert(refreshers, Paint)
    Paint()

    local shared = BuildGroup(panel, nil, 48)
    local text = shared:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetJustifyH("LEFT")
    text:SetPoint("LEFT", shared, "LEFT", 10, 0)
    text:SetPoint("RIGHT", shared, "RIGHT", -130, 0)
    text:SetTextColor(unpack(T.muted))
    text:SetText("Boss mod calls, early warning and buttons come from Defensives.")
    local open = CastAheadWindow.Button(shared, "Open Defensives", 110)
    open:SetPoint("RIGHT", shared, "RIGHT", -10, 0)
    open:SetScript("OnClick", function() CastAheadUI.ShowTab("Defensives") end)
end

function BuildDefensives(panel)
    if not CastAheadSaves then
        local note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        CastAheadWindow.Pin(panel, note, "TOPLEFT", panel, "TOPLEFT", COL_X, -6)
        note:SetText("Restart the game to finish the CastAhead update - defensive calls are off until then.")
        panel.flowBottom = function() return note:GetStringHeight() + 10 end
        return
    end
    local group = BuildGroup(panel, nil, DEFENSIVES_H)
    local Paint
    local calls = BuildSwitch(panel, "saveCalls", { "TOPLEFT", group, "TOPLEFT", 10, -6 }, CastAheadOptions.SavesSwitchChanged)
    calls.text:SetTextColor(unpack(T.gold))
    local boss = BuildSwitch(panel, "bossAdapter", { "TOPLEFT", calls, "BOTTOMLEFT", 0, -4 }, function(on)
        Redraw()
        if not on and CastAheadSaves then
            CastAheadSaves.CancelPrefix("dbm:")
            CastAheadSaves.CancelPrefix("bw:")
        end
    end)
    local function CallsOn() return CastAheadConfig.DungeonSaves() or CastAheadConfig.RaidSaves() end
    local stage = BuildStage(panel, group)
    stage.Picture(calls, SmallCenterPicture("DEFENSIVE", CastAheadConfig.DungeonSaves, "Off - no defensive calls"))
    TestButton(panel, calls, 0, "One sample defensive call with your buttons, in the centre and out loud.",
        CastAheadConfig.SaveCalls, function() return CastAheadCore.FeatureTest("defensive") end)
    local bossLine = Note(panel, boss, "Adds calls for boss abilities DBM or BigWigs announce.")
    local sharedLine = Note(panel, bossLine, "Boss mods, early warning and buttons also apply to raid defensive calls.")
    local status = Note(panel, sharedLine, "")
    local early, earlyLabel = BuildSlider(panel, {
        key = "saveLeadSeconds",
        default = 0,
        min = 0, max = CastAheadConfig.SAVE_LEAD_MAX,
        low = "off", high = CastAheadConfig.SAVE_LEAD_MAX .. "s",
        point = { "TOPLEFT", status, "BOTTOMLEFT", 6, -14 },
        width = COL_W - 50,
        caption = function(value)
            return value > 0
                and string.format("Defensive early warning: %ds", value)
                or "Defensive early warning: off"
        end,
        after = function() stage.Paint() end,
    })
    stage.Picture(early, WarningStrip(CastAheadConfig.SaveLead, CallsOn, "Off - defensive calls are off"))

    local store = CastAheadSaves.Store
    local list = BuildButtonList(panel, store, "def", "Defensive", "Empty - no defensive call")
    CastAheadWindow.SpecBar(list, 0, -SPEC_BAR_PAD, Refresh, function()
        return (panel:GetRight() or 0) - COL_X - (list:GetLeft() or 0)
    end)
    panel:HookScript("OnSizeChanged", CastAheadWindow.PaintSpecBars)
    list.flowPad = SPEC_BAR_PAD
    table.insert(refreshers, CastAheadWindow.PaintSpecBars)

    local reset = CastAheadWindow.Button(panel, "Reset to default", 110)
    reset:SetPoint("TOPLEFT", early, "BOTTOMLEFT", -10, -24)
    local caveat = Caveat(panel, "the hits, their timings and the shipped button lists come from logs and may be wrong or missing.", "save")
    reset:SetScript("OnClick", function()
        if StaticPopup_Show then StaticPopup_Show("CASTAHEAD_RESET_SAVES") end
    end)

    local note = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetJustifyH("LEFT")
    note:SetJustifyV("TOP")
    note:SetWordWrap(true)
    note:SetText("|cffaaaaaaNo shipped defensive lists for this specialization.|r")
    panel.flowBottom = function(y)
        local width, h = math.max(panel:GetWidth() - 2 * COL_X, 1), 0
        if note:IsShown() then
            note:ClearAllPoints()
            note:SetPoint("TOPLEFT", panel, "TOPLEFT", COL_X, -(y + 10))
            note:SetWidth(width)
            h = note:GetStringHeight() + 10
        end
        if caveat.text:IsShown() then h = h + 10 + caveat.Place(COL_X, y + h + 10, width) end
        return h
    end

    Paint = function()
        local on = CallsOn()
        local spec = CastAheadSaves and CastAheadSaves.ViewSpecID()
        local shipped = spec and CastAheadSaveButtons and CastAheadSaveButtons[spec] and true or false
        status:SetText("|cffaaaaaa" .. (CastAheadBossAdapter and CastAheadBossAdapter.Status() or "No boss mod") .. "|r")
        local alpha = on and 1 or OFF_ALPHA
        for _, w in ipairs({ boss, bossLine, sharedLine, status, early, earlyLabel, list, reset, caveat.text, caveat.button, note }) do w:SetAlpha(alpha) end
        note:SetShown(not shipped)
        list:SetShown(shipped)
        reset:SetShown(shipped)
        -- Switch rows, the boss notes, slider, then the reset button or the slider's end labels.
        stage.Fit(6 + 2 * calls:GetHeight() + 4 + bossLine:GetStringHeight() + sharedLine:GetStringHeight()
            + status:GetStringHeight() + 3 * 2 + 14 + earlyLabel:GetStringHeight() + 12
            + early:GetHeight() + (shipped and 24 + reset:GetHeight() or 14) + 10)
        panel:Relayout()
    end
    table.insert(refreshers, Paint)
    table.insert(listRefreshers, Paint)
end

local BURST_DIFFICULTIES = { { 14, "Normal" }, { 15, "Heroic" }, { 16, "Mythic" }, { 8, "Keys" } }
local REPORT_KINDS = {
    { key = "cast", label = "Wrong trash call", ask = "Anything else about what happened:",
      what = { "Called, but the mob never cast it", "Cast, but CastAhead said nothing", "Named the wrong spell",
               "Called too early", "Called too late", "Wrong call type (kick, dodge, AoE...)" } },
    { key = "save", label = "Wrong defensive call", ask = "Anything else about what happened:",
      what = { "Needed a defensive", "No defensive was needed", "No call at all",
               "Called too early", "Called too late" } },
    { key = "burst", label = "Burst timing off", ask = "The time it called and what fit your group better:",
      what = { "Called too early", "Called too late", "Not a phase worth bursting", "A burst phase it missed" } },
    { key = "bug", label = "Bug or error", ask = "What you did and what went wrong (paste any Lua error):",
      what = { "Lua error", "Something on screen looks wrong", "A setting does not work" } },
    { key = "idea", label = "Idea", ask = "What would help you:" },
}
local LEVEL_MIN, LEVEL_MAX, LEVEL_DEFAULT = 2, 40, 12
local REPORT_OFTEN = { "Every time", "Sometimes", "Once" }
local function NewPicks() return { level = LEVEL_DEFAULT } end
local reportKind, pick = "cast", NewPicks()

local function KindOf(key)
    for _, k in ipairs(REPORT_KINDS) do if k.key == key then return k end end
    return REPORT_KINDS[1]
end

local function InPlay(key) return key == "cast" or key == "save" end

function CastAheadOptions.SetReportPicks(picks) pick = picks or NewPicks() end

function CastAheadOptions.ReportText(key)
    local kind = KindOf(key)
    local meta = C_AddOns and C_AddOns.GetAddOnMetadata
    local game, build
    if GetBuildInfo then game, build = GetBuildInfo() end
    local lines = {
        "CastAhead report: " .. kind.label,
        string.format("Addon %s, game %s (%s), %s", meta and meta("CastAhead", "Version") or "?", game or "?", build or "?",
            GetLocale and GetLocale() or "?"),
    }
    local spec = CastAheadSaves and CastAheadSaves.SpecID()
    local info = spec and GetSpecializationInfoByID and { GetSpecializationInfoByID(spec) }
    lines[#lines + 1] = "Spec: " .. (info and string.format("%s %s", info[2] or "?", info[7] or "?") or "none")
    local dungeon = pick.dungeon or CastAheadWindow.Dungeon and CastAheadWindow.Dungeon()
    if kind.key == "burst" then
        for _, d in ipairs(BURST_DIFFICULTIES) do
            if d[1] == (pick.boss and pick.boss.diff or CastAheadWindow.RaidDifficulty()) then
                lines[#lines + 1] = pick.boss and string.format("Boss: %s (%s, encounter %d)", pick.boss.name, d[2], pick.boss.id)
                    or "Burst guide: " .. d[2]
            end
        end
        if not pick.boss then
            lines[#lines + 1] = "Dungeon picked: " .. (dungeon and CastAheadData[dungeon] and CastAheadData[dungeon].name or "?")
        end
        lines[#lines + 1] = "Burst windows: " .. OnOff(CastAheadConfig.BurstCalls())
    elseif kind.key ~= "idea" then
        lines[#lines + 1] = "Dungeon picked: " .. (dungeon and CastAheadData[dungeon] and CastAheadData[dungeon].name or "?")
        lines[#lines + 1] = string.format("Defensive calls: dungeons %s, raids %s, boss mod: %s",
            OnOff(SwitchOn("saveCalls")), OnOff(CastAheadConfig.RaidSaves()),
            CastAheadBossAdapter and CastAheadBossAdapter.Status() or "none")
    end
    if InPlay(kind.key) and pick.spell then
        lines[#lines + 1] = string.format("Spell: %s (%d) from %s", pick.spell.name, pick.spell.id, pick.spell.mob or "?")
    end
    if kind.what and pick.what then lines[#lines + 1] = "Problem: " .. pick.what end
    if InPlay(kind.key) and pick.level then lines[#lines + 1] = "Key level: +" .. pick.level end
    if kind.key ~= "idea" and pick.often then lines[#lines + 1] = "How often: " .. pick.often end
    if kind.key == "cast" and CastAheadConfig.Dev() then
        lines[#lines + 1] = "Key journal: paste the /ca report text below for exact timings."
    end
    lines[#lines + 1] = ""
    lines[#lines + 1] = kind.ask
    lines[#lines + 1] = ""
    return table.concat(lines, "\n")
end

function CastAheadOptions.ShowReport(key)
    if key and key ~= reportKind then reportKind, pick.spell, pick.what = key, nil, nil end
    if CastAheadUI and CastAheadUI.ShowTab then CastAheadUI.ShowTab("Report") end
end

local function SortedBy(list, field)
    table.sort(list, function(a, b) return a[field] < b[field] end)
    return list
end

function BuildReport(panel)
    local intro = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    CastAheadWindow.Pin(panel, intro, "TOPLEFT", panel, "TOPLEFT", COL_X, -6)
    intro:SetJustifyH("LEFT")
    intro:SetText("|cffaaaaaaPick what it is about, finish the text in the box, copy all of it and paste it into a new GitHub issue or a CurseForge comment. No names of people are included.|r")
    panel.flowTop = 30
    local kinds = BuildGroup(panel, "What to report", 36 + #REPORT_KINDS * 24)
    local details = BuildGroup(panel, "Details", 60)
    local box, shownKind, Rebuild
    local buttons, rows = {}, {}

    local function Row(label, options, current, choose, control)
        local row = { title = label, current = current }
        row.label = details:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.control = control or UI.Dropdown(details, options, COL_W - 104, 24, function(value)
            choose(value)
            Rebuild()
        end)
        if not control then row.control:SetPlaceholder("Pick one") end
        rows[#rows + 1] = row
        return row
    end

    local function SpellOption(s, text)
        local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(s.id)
        return { text = icon and string.format("|T%s:16|t %s", icon, text) or text, value = s }
    end

    -- A list marks its picked entry by identity, so the entry that stands for the present pick carries the pick itself.
    local function Same(a, b)
        return a and a.id == b.id and a.mob == b.mob and a.diff == b.diff and a or b
    end

    local place = Row(function() return reportKind == "burst" and "Boss" or "Dungeon" end, function()
        local out = {}
        if reportKind == "burst" then
            for _, d in ipairs(BURST_DIFFICULTIES) do
                local bosses = {}
                for id, byDifficulty in pairs(CastAheadBurstWindows or {}) do
                    local w = byDifficulty[d[1]]
                    if w then bosses[#bosses + 1] = { id = id, diff = d[1], name = w.name or tostring(id) } end
                end
                if #bosses > 0 then out[#out + 1] = { text = d[2], header = true } end
                for _, boss in ipairs(SortedBy(bosses, "name")) do
                    out[#out + 1] = { text = boss.name, value = Same(pick.boss, boss) }
                end
            end
            return out
        end
        local dungeons = {}
        for id, data in pairs(CastAheadData) do dungeons[#dungeons + 1] = { id = id, name = data.name or tostring(id) } end
        for _, d in ipairs(SortedBy(dungeons, "name")) do out[#out + 1] = { text = d.name, value = d.id } end
        return out
    end, function()
        if reportKind == "burst" then return pick.boss end
        return pick.dungeon or CastAheadWindow.Dungeon()
    end, function(value)
        if reportKind == "burst" then pick.boss = value else pick.dungeon, pick.spell = value, nil end
    end)
    place.kinds = { cast = true, save = true, burst = true, bug = true }

    local spell = Row(function() return "Spell" end, function()
        local dungeon = pick.dungeon or CastAheadWindow.Dungeon()
        local out = {}
        if reportKind == "save" then
            local hits = {}
            for _, r in ipairs(CastAheadSaves and CastAheadSaves.ViewRows(dungeon) or {}) do
                hits[#hits + 1] = { id = r.id, name = r.name, mob = r.mob }
            end
            for _, s in ipairs(SortedBy(hits, "name")) do
                out[#out + 1] = SpellOption(Same(pick.spell, s), string.format("%s (%s)", s.name, s.mob or "?"))
            end
            return out
        end
        local byMob, mobs = {}, {}
        for _, c in ipairs(CastAheadData[dungeon] or {}) do
            local mob = c.mob or "?"
            if not byMob[mob] then byMob[mob] = {} mobs[#mobs + 1] = { name = mob } end
            byMob[mob][#byMob[mob] + 1] = { id = c.spell, name = c.name or tostring(c.spell), mob = mob }
        end
        for _, m in ipairs(SortedBy(mobs, "name")) do
            out[#out + 1] = { text = m.name, header = true }
            for _, s in ipairs(SortedBy(byMob[m.name], "name")) do
                out[#out + 1] = SpellOption(Same(pick.spell, s), s.name)
            end
        end
        return out
    end, function() return pick.spell end, function(value) pick.spell = value end)
    spell.control:SetScript("OnEnter", function(self)
        if not pick.spell then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetSpellByID(pick.spell.id)
        GameTooltip:Show()
    end)
    spell.kinds = { cast = true, save = true }

    local what = Row(function() return "Problem" end, function() return Choices(KindOf(reportKind).what or {}) end,
        function() return pick.what end, function(value) pick.what = value end)
    what.kinds = { cast = true, save = true, burst = true, bug = true }

    local stepper = CreateFrame("Frame", nil, details)
    stepper:SetSize(COL_W - 104, 24)
    local levelBox = CreateFrame("EditBox", nil, stepper, "InputBoxTemplate")
    levelBox:SetSize(44, 20)
    levelBox:SetPoint("LEFT", stepper, "LEFT", 36, 0)
    levelBox:SetAutoFocus(false)
    levelBox:SetNumeric(true)
    levelBox:SetMaxLetters(2)
    levelBox:SetJustifyH("CENTER")
    local function SetLevel(value)
        pick.level = value and math.min(LEVEL_MAX, math.max(LEVEL_MIN, value)) or nil
        levelBox:SetText(pick.level and tostring(pick.level) or "")
        Rebuild()
    end
    levelBox:SetScript("OnTextChanged", function(self, typed)
        if not typed then return end
        local value = tonumber(self:GetText())
        pick.level = value and math.min(LEVEL_MAX, math.max(LEVEL_MIN, value)) or nil
        Rebuild()
    end)
    levelBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() SetLevel(pick.level) end)
    levelBox:SetScript("OnEscapePressed", levelBox.ClearFocus)
    local minus = CastAheadWindow.Button(stepper, "-", 28)
    minus:SetPoint("LEFT", stepper, "LEFT", 0, 0)
    minus:SetScript("OnClick", function() SetLevel(pick.level and pick.level - 1 or LEVEL_DEFAULT) end)
    local plus = CastAheadWindow.Button(stepper, "+", 28)
    plus:SetPoint("LEFT", levelBox, "RIGHT", 4, 0)
    plus:SetScript("OnClick", function() SetLevel(pick.level and pick.level + 1 or LEVEL_DEFAULT) end)
    local level = Row(function() return "Key level" end, nil, nil, nil, stepper)
    level.kinds = { cast = true, save = true }
    level.refresh = function()
        if not levelBox:HasFocus() then levelBox:SetText(pick.level and tostring(pick.level) or "") end
    end

    local often = Row(function() return "How often" end, Choices(REPORT_OFTEN),
        function() return pick.often end, function(value) pick.often = value end)
    often.kinds = { cast = true, save = true, burst = true, bug = true }

    local function Paint()
        if shownKind ~= reportKind then
            shownKind = reportKind
            box:SetText(CastAheadOptions.ReportText(reportKind))
        end
        for i, k in ipairs(REPORT_KINDS) do
            local on = k.key == reportKind
            buttons[i]:SetBackdropColor(unpack(on and T.selected or T.panel))
            buttons[i].label:SetTextColor(unpack(on and T.gold or T.text))
        end
        local y = -28
        for _, row in ipairs(rows) do
            local on = row.kinds[reportKind] == true
            row.label:SetShown(on)
            row.control:SetShown(on)
            if on then
                row.label:SetText(row.title())
                row.label:SetPoint("TOPLEFT", details, "TOPLEFT", 10, y - 6)
                row.control:SetPoint("TOPLEFT", details, "TOPLEFT", 90, y)
                if row.current then row.control:Select(row.current()) end
                if row.refresh then row.refresh() end
                y = y - 30
            end
        end
        details:SetShown(y < -28)
        details:SetHeight(-y + 6)
        panel:Relayout()
    end
    Rebuild = function()
        local ask = KindOf(reportKind).ask .. "\n"
        local old = box:GetText()
        local _, stop = old:find(ask, 1, true)
        box:SetText(CastAheadOptions.ReportText(reportKind) .. (stop and old:sub(stop + 1) or ""))
        Paint()
    end
    for i, k in ipairs(REPORT_KINDS) do
        local b = CastAheadWindow.Button(kinds, k.label, COL_W - 20)
        b:SetPoint("TOPLEFT", kinds, "TOPLEFT", 10, -26 - (i - 1) * 24)
        b:SetScript("OnClick", function()
            if reportKind ~= k.key then pick.spell, pick.what = nil, nil end
            reportKind, shownKind = k.key, nil
            Paint()
        end)
        buttons[i] = b
    end

    local area = BuildGroup(panel, "Report text", 300, true)
    local scroll = UI.ScrollFrame(area)
    scroll:SetPoint("TOPLEFT", area, "TOPLEFT", 10, -26)
    scroll:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", -24, 74)
    box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetFontObject(ChatFontNormal)
    box:SetAutoFocus(false)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    scroll:SetScrollChild(box)
    local all = CastAheadWindow.Button(area, "Select all", 90)
    all:SetPoint("BOTTOMLEFT", area, "BOTTOMLEFT", 10, 44)
    all:SetScript("OnClick", function()
        box:SetFocus()
        box:HighlightText()
    end)
    local fresh = CastAheadWindow.Button(area, "Start over", 90)
    fresh:SetPoint("LEFT", all, "RIGHT", 6, 0)
    fresh:SetScript("OnClick", function()
        pick, shownKind = NewPicks(), nil
        Paint()
    end)
    local copyHint = area:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    copyHint:SetPoint("LEFT", fresh, "RIGHT", 10, 0)
    copyHint:SetText("|cffaaaaaaCtrl+C copies the selection.|r")
    local where = area:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    where:SetPoint("BOTTOMLEFT", area, "BOTTOMLEFT", 10, 16)
    where:SetText("New GitHub issue:")
    local link = CopyBox(area, REPORT_URL, 420)
    link:SetPoint("LEFT", where, "RIGHT", 12, 0)

    panel.flowBottom = function(y)
        local width = math.max(panel:GetWidth() - 2 * COL_X, COL_W)
        intro:SetWidth(width)
        area:ClearAllPoints()
        area:SetPoint("TOPLEFT", panel, "TOPLEFT", COL_X, -(y + COL_GAP))
        area:SetWidth(width)
        box:SetWidth(width - 40)
        return area:GetHeight() + COL_GAP
    end
    table.insert(refreshers, Paint)
end

local SOUND_ROW_H = 26

-- The choices for one call: `first` ("" as value) when given, Off, then every sound LibSharedMedia knows.
function CastAheadOptions.SoundOptions(first)
    local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
    local out = {}
    if first then out[1] = { text = first, value = "" } end
    out[#out + 1] = { text = "Off", value = CastAheadConfig.SOUND_OFF }
    for _, name in ipairs(lsm and lsm:List("sound") or {}) do
        if name ~= CastAheadConfig.SOUND_OFF then out[#out + 1] = { text = name, value = name } end
    end
    return out
end

local MISSING = { voice = "plays Voice", speech = "plays Game speech", beep = "plays a beep" }

-- What the list of a picked sound reads; a sound whose addon is gone says what is heard instead.
function CastAheadOptions.SoundLabel(name)
    local kind = CastAheadConfig.SoundFor(name)
    if kind == "off" then return "Off" end
    if kind == "sound" then return name end
    return "Missing, " .. (CastAheadConfig.Enabled("sound") and MISSING[kind] or "Sound is off") .. ": " .. name
end

function BuildSounds(panel)
    local function Tip(control, title, text)
        control:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(title, 1, 1, 1)
            GameTooltip:AddLine(text, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        control:SetScript("OnLeave", GameTooltip_Hide)
    end
    local function Label(parent, text)
        local label = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetJustifyH("LEFT")
        label:SetText(text)
        return label
    end
    local function Grey(parent, text, inset)
        local note = Label(parent, text)
        note:SetTextColor(unpack(T.muted))
        note:SetWordWrap(true)
        Column(panel, function(w) note:SetWidth(w - inset) end)
        return note
    end
    local function Changed()
        RedrawAndSaves()
        Refresh()
        panel:Relayout()
    end

    local all = BuildGroup(panel, "All calls", 150)
    local play = UI.Dropdown(all, PLAY_MODES, 140, 22, function(mode)
        CastAheadConfig.SetEnabled("voice", mode ~= "beep")
        if mode ~= "beep" then CastAheadConfig.Set("voiceTTS", mode == "speech" or nil) end
        Changed()
    end)
    play:SetPoint("TOPLEFT", all, "TOPLEFT", 110, -28)
    Label(all, "Play"):SetPoint("LEFT", play, "LEFT", -100, 0)
    Tip(play, "Play", "Voice: the addon's recorded calls. Game speech: the game's own combat voice. Beep: a short game sound for each kind of call.")
    local test = CastAheadWindow.Button(all, "Test", 50)
    test:SetPoint("LEFT", play, "RIGHT", 8, 0)
    test:SetScript("OnClick", function() CastAheadCore.PreviewMedia(nil, CastAheadMatch.ADVICE.KICK) end)

    -- The game speaks only while its own Combat Audio Alerts are on.
    local speechOff = Grey(all, "Combat Audio Alerts are off in the game's Accessibility options. The recorded voice plays instead.", 120)
    speechOff:SetPoint("TOPLEFT", play, "BOTTOMLEFT", 0, -4)
    speechOff:SetTextColor(1, 0.38, 0.38)
    local openGame = CastAheadWindow.Button(all, "Open game options", 130)
    openGame:SetPoint("TOPLEFT", speechOff, "BOTTOMLEFT", 0, -4)
    openGame:SetScript("OnClick", function()
        if not (Settings and Settings.OpenToCategory) then return end
        local id
        for _, c in ipairs(SettingsPanel and SettingsPanel:GetAllCategories() or {}) do
            if c:GetName() == ACCESSIBILITY_AUDIO_LABEL then id = c:GetID() break end
        end
        Settings.OpenToCategory(id, CAA_ENABLE_COMBAT_AUDIO_ALERTS)
    end)

    local channel = UI.Dropdown(all, Choices(CastAheadConfig.CHANNELS), 140, 22, function(name)
        CastAheadConfig.Set("soundChannel", name ~= CastAheadConfig.CHANNEL_DEFAULT and name or nil)
        SaveRefresh()
    end)
    Label(all, "Volume follows"):SetPoint("LEFT", channel, "LEFT", -100, 0)
    Tip(channel, "Volume follows", "Which of the game's volume sliders (Options > Sound) controls the calls. Master follows the master volume only. Pick Dialog to set the calls apart and turn the game's effects down without losing them.")
    local note = Grey(all, "Debuffs on you and some burst calls use the recorded voice. With Beep they are silent.", 20)

    local own = BuildGroup(panel, "Different for these calls", 100)
    local rows, adding = {}, nil
    local offNote = Grey(own, "Off also silences debuffs on you and some burst calls. They have no icon.", 20)
    local rest = Grey(own, "", 20)
    local function Pick(key, name)
        CastAheadDB = CastAheadDB or {}
        CastAheadDB.sounds = CastAheadDB.sounds or {}
        CastAheadDB.sounds[key] = name
        if adding == key then adding = nil end
        Changed()
    end
    local function Row(i)
        if rows[i] then return rows[i] end
        local row = CreateFrame("Frame", nil, own)
        row:SetHeight(SOUND_ROW_H)
        row:SetPoint("TOPLEFT", own, "TOPLEFT", 10, -28 - (i - 1) * SOUND_ROW_H)
        row:SetPoint("RIGHT", own, "RIGHT", -10, 0)
        row.label = Label(row, "")
        row.label:SetPoint("LEFT", row, "LEFT", 0, 0)
        row.label:SetWidth(96)
        row.label:SetWordWrap(false)
        row.sound = UI.Dropdown(row, function() return CastAheadOptions.SoundOptions() end, 240, 22, function(name) Pick(row.key, name) end)
        row.sound:SetPoint("LEFT", row, "LEFT", 100, 0)
        Column(panel, function(w) row.sound:SetWidth(math.max(math.min(w - 204, 260), 140)) end)
        row.sound:SetPlaceholder("Pick a sound")
        row.sound.onPreview = function(name) CastAheadCore.PreviewMedia(name, CastAheadMatch.ADVICE[row.key]) end
        row.test = CastAheadWindow.Button(row, "Test", 50)
        row.test:SetPoint("LEFT", row.sound, "RIGHT", 6, 0)
        row.test:SetScript("OnClick", function() CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE[row.key]) end)
        row.remove = CastAheadWindow.Button(row, "X", 22)
        row.remove:SetPoint("LEFT", row.test, "RIGHT", 6, 0)
        row.remove:SetScript("OnClick", function() Pick(row.key, nil) end)
        Tip(row.remove, "Remove", "This call plays like all the others again.")
        rows[i] = row
        return row
    end
    local function CallName(key)
        local advice = CastAheadMatch.ADVICE[key]
        return string.format("|cff%02x%02x%02x%s|r", advice.r * 255, advice.g * 255, advice.b * 255, advice.label)
    end
    local add = UI.Dropdown(own, function()
        local out = {}
        for _, key in ipairs(SOUND_ROWS) do
            if not SoundPick(key) and key ~= adding then out[#out + 1] = { text = CallName(key), value = key } end
        end
        return out
    end, 160, 22, function(key)
        adding = key
        Refresh()
        panel:Relayout()
        return false
    end)
    add:SetPlaceholder("Add a call")
    panel:HookScript("OnHide", function() adding = nil end)

    table.insert(refreshers, function()
        local mode = CastAheadConfig.PlayMode()
        play:Select(mode)
        channel:Select(CastAheadConfig.SoundChannel())
        local api = C_CombatAudioAlert
        local mute = mode == "speech" and not (api and api.IsEnabled and api.IsEnabled())
        speechOff:SetShown(mute)
        openGame:SetShown(mute)
        local y = 28 + 22 + 8
        if mute then y = y + speechOff:GetStringHeight() + 4 + 20 + 8 end
        channel:SetPoint("TOPLEFT", all, "TOPLEFT", 110, -y)
        note:SetPoint("TOPLEFT", all, "TOPLEFT", 10, -(y + 22 + 8))
        all:SetHeight(y + 22 + 8 + note:GetStringHeight() + 10)

        local n, off = 0, false
        for _, key in ipairs(SOUND_ROWS) do
            local name = SoundPick(key)
            if name or key == adding then
                n = n + 1
                local row = Row(n)
                row.key = key
                row.label:SetText(CallName(key))
                row.sound:Select(name, name and CastAheadOptions.SoundLabel(name) or nil)
                local audible = name ~= nil and name ~= CastAheadConfig.SOUND_OFF
                row.test:SetEnabled(audible)
                row.test:SetAlpha(audible and 1 or OFF_ALPHA)
                row:Show()
                off = off or name == CastAheadConfig.SOUND_OFF
            end
        end
        for i = n + 1, #rows do rows[i]:Hide() end
        local at = 28 + n * SOUND_ROW_H + (n > 0 and 4 or 0)
        offNote:SetShown(off)
        offNote:SetPoint("TOPLEFT", own, "TOPLEFT", 10, -at)
        if off then at = at + offNote:GetStringHeight() + 6 end
        local left = #SOUND_ROWS - n
        rest:SetText(n == 0 and string.format("None. All %d calls play: %s.", left, PLAY_NAMES[mode])
            or left == 0 and "Every call has its own sound."
            or string.format("The other %d play: %s.", left, PLAY_NAMES[mode]))
        rest:SetPoint("TOPLEFT", own, "TOPLEFT", 10, -at)
        at = at + rest:GetStringHeight() + 8
        add:SetPoint("TOPLEFT", own, "TOPLEFT", 10, -at)
        add:SetEnabled(left > 0)
        own:SetHeight(at + 22 + 10)
    end)
    panel:RegisterEvent("CVAR_UPDATE")
    panel:SetScript("OnEvent", function()
        if not panel:IsVisible() then return end
        Refresh()
        panel:Relayout()
    end)
end

BUILDERS = { General = BuildGeneral, Sounds = BuildSounds, Defensives = BuildDefensives, RaidFeatures = BuildRaidFeatures,
             Development = BuildDevelopment, Report = BuildReport }
local MENU_GROUPS = { Report = "Feedback" }
local MENU_LABELS = { RaidFeatures = "Raid" }

for _, name in ipairs(CastAheadOptions.TABS) do
    local host
    CastAheadWindow.Register(name, MENU_GROUPS[name] or "Settings",
        function(h) host = h end,
        function() CastAheadOptions.ShowPanel(host, name) end,
        nil, nil, MENU_LABELS[name])
end
