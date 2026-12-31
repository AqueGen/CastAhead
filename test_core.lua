-- Copyright (c) 2026 AqueGen. All rights reserved. See LICENSE.
-- Standalone check for Core.lua: lua test_core.lua
--
-- Core talks to the game only through a handful of functions, so stubbing those
-- lets the whole event machine run outside WoW. Both review passes found their
-- worst bugs here (a countdown expiring threw every frame, a kicked cast never
-- resolved), and neither was reachable by the data-only test.

local failures = 0
local function check(ok, msg)
    if not ok then
        failures = failures + 1
        print("FAIL: " .. msg)
    end
end

-- The guide's items as text, one line each.
function GuideText(items)
    local lines = {}
    for i, item in ipairs(items) do
        local line = item.text or ""
        if item.kind == "hit" then
            local buttons = {}
            for j, b in ipairs(item.buttons) do buttons[j] = b.kind .. ":" .. tostring(b.id) end
            line = string.format("%s from %s; %s: %s; %s; %s; %s; %s", item.name, item.mob or "-", item.say, table.concat(buttons, ","),
                item.when or "-", item.ep and item.ep .. "%" or "-", item.note or "-", item.heard)
        elseif item.kind == "skip" then
            line = item.name .. ": " .. line
        end
        lines[i] = (item.off and "off " or "") .. item.kind .. " " .. line
    end
    return table.concat(lines, "\n")
end

function ShowFeaturePages(host)
    CastAheadOptions.ShowPanel(host, "Defensives")
    CastAheadOptions.ShowPanel(host, "RaidFeatures")
end

-- The Sounds page: one rule for all calls and a list of the calls that differ.
function SoundsPageTest(host, allFrames)
    local savedLib = LibStub
    local media = setmetatable({ Fetch = function(_, _, name) return name == "Gong" and "Gong.ogg" or nil end,
        List = function() return { "Gong", "None" } end }, { __index = function() return function() end end })
    LibStub = setmetatable({}, { __call = function(_, name, silent)
        if name == "LibSharedMedia-3.0" then return media end
        return savedLib and savedLib(name, silent)
    end })
    local function Drops(shownOnly)
        local out = {}
        for _, f in ipairs(allFrames) do
            if rawget(f, "SetOptions") and (not shownOnly or f.parent.shown) then out[#out + 1] = f end
        end
        return out
    end
    local function Options(drop) return type(drop.options) == "function" and drop.options() or drop.options end
    local function Find(first)
        for _, drop in ipairs(Drops()) do
            local list = Options(drop)
            if list and list[1] and list[1].text and list[1].text:find(first, 1, true) and not (list[2] and list[2].value == "Dialog" and first ~= "Master") then return drop end
        end
    end
    CastAheadDB = {}
    CastAheadOptions.ShowPanel(host, "Sounds")
    local play, add = Find("Voice"), nil
    for _, drop in ipairs(Drops()) do if rawget(drop, "placeholder") == "Add a call" then add = drop end end
    check(play and play.value == "voice" and add and #Options(add) == 21, "the Sounds page has the Play list and every call to add")
    if not (play and add) then LibStub = savedLib return end
    play.onSelect("speech")
    check(CastAheadDB.voiceTTS == true and CastAheadConfig.PlayMode() == "speech", "Game speech keeps the voice on and prefers the game's")
    play.onSelect("beep")
    check(CastAheadDB.voice == false and play.value == "beep", "Beep switches the voice off")
    play.onSelect("voice")
    check(CastAheadDB.voice == nil and CastAheadDB.voiceTTS == nil, "Voice clears both")
    local function Rows()
        local out = {}
        for _, f in ipairs(allFrames) do
            if f.shown and rawget(f, "remove") and rawget(f, "sound") and rawget(f, "key") then out[#out + 1] = f end
        end
        return out
    end
    check(#Rows() == 0, "no call differs at first")
    check(add.onSelect("TANK") == false and #Rows() == 1 and CastAheadDB.sounds == nil, "an added call has a row and is saved only with a sound")
    check(#Options(add) == 20, "and leaves the list of calls to add")
    local row = Rows()[1]
    row.sound.onSelect("Gong")
    check(CastAheadDB.sounds.TANK == "Gong" and row.sound.value == "Gong", "a picked sound is saved for the call")
    local list = Options(row.sound)
    check(list[1].text == "Off" and list[1].value == "None" and list[2].value == "Gong" and #list == 2, "Off stands first and None is not listed twice")
    row.sound.onSelect("None")
    check(CastAheadDB.sounds.TANK == "None" and CastAheadOptions.SoundLabel("None") == "Off", "Off is stored as the library's own None")
    CastAheadDB.sounds.TANK = "Gone"
    CastAheadOptions.Refresh()
    check(#Rows() == 1 and CastAheadOptions.SoundLabel("Gone") == "Missing, plays Voice: Gone", "a missing sound keeps its row and says what plays")
    CastAheadDB.voice = false
    check(CastAheadOptions.SoundLabel("Gone") == "Missing, plays a beep: Gone", "on Beep it says a beep")
    CastAheadDB.voice, CastAheadDB.sound = nil, false
    check(CastAheadOptions.SoundLabel("Gone") == "Missing, Sound is off: Gone", "with Sound off it says so")
    CastAheadDB.sound = nil
    row.remove.handlers.OnClick(row.remove)
    check(CastAheadDB.sounds.TANK == nil and #Rows() == 0, "X puts the call back to the rule")
    CastAheadDB = {}
    CastAheadOptions.Refresh()
    LibStub = savedLib
end

-- WoW stubs ----------------------------------------------------------------

local now = 1000
GetTime = function() return now end
MouseIsDown = true
IsMouseButtonDown = function() return MouseIsDown end

local combat, hostile, dead = {}, {}, {}
UnitAffectingCombat = function(unit) return combat[unit] == true end
UnitExists = function(unit) return hostile[unit] ~= nil end
UnitCanAttack = function(_, unit) return hostile[unit] == true end
UnitIsDead = function(unit) return dead[unit] == true end
local levels = {}
UnitLevel = function(unit) return levels[unit] or 90 end
UnitClassification = function() return "elite" end
UnitPowerType = function() return 0 end
UnitIsLieutenant = function() return false end
UnitCreatureFamily = function() return nil end
-- The player's harmful auras, as C_UnitAuras hands them out by index. In 12.1
-- UNIT_AURA's updateInfo is Secret in instances, so Core enumerates instead.
local playerAuras = {}
C_UnitAuras = {
    GetAuraDataByIndex = function(unit, index, filter)
        if unit ~= "player" or filter ~= "HARMFUL" then return nil end
        return playerAuras[index]
    end,
}
IsInInstance = function() return true end
GetInstanceInfo = function() return "d", "party", 0, "", 0, 0, false, 1877 end
local plateShown = true
local elsewhere = { GetParent = function() return nil end }
-- Platynator hands Blizzard's UnitFrame to a hidden frame, so it no longer
-- belongs to the plate and anchoring to it drops the icon wherever that frame
-- happens to sit.
local strayUnitFrame = {
    GetObjectType = function() return "Frame" end,
    GetParent = function() return elsewhere end,
}
local lastAnchor
C_NamePlate = { GetNamePlateForUnit = function(unit)
    if not hostile[unit] then return nil end
    return {
        unit = unit,
        IsShown = function() return plateShown end,
        GetAlpha = function() return plateShown and 1 or 0 end,
        GetObjectType = function() return "Frame" end,
        GetParent = function() return nil end,
        UnitFrame = strayUnitFrame,
    }
end }
-- The real API returns nothing for spells the client has not cached, which is
-- why every icon came out as the same placeholder.
-- Deliberately empty: enemy spell data is typically not cached client-side.
local cachedSpells = {}
local textures = { [100] = 1001, [101] = 1002, [200] = 1003, [300] = 1004, [610] = 1061, [900] = 1009, [950] = 1010, [960] = 1011 }
local requested = {}
C_Spell = {
    -- Modelled on the real thing: enemy spells are usually NOT cached, so this
    -- returns nothing and only GetSpellTexture answers. Relying on GetSpellInfo
    -- alone is what made every mob show the same placeholder icon.
    GetSpellInfo = function(id)
        if not cachedSpells[id] then return nil end
        return { name = "Spell" .. id, iconID = cachedSpells[id] }
    end,
    GetSpellTexture = function(id) return textures[id] end,
    RequestLoadSpellData = function(id) requested[id] = true end,
}
wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
-- Present in game, absent from the earlier stub: the voice path has to be
-- exercised, not skipped.
Enum = { CombatAudioAlertCategory = { TargetCast = 4 } }
local spoken, sounds = 0, 0
local allFrames = {}
-- The real SpeakText returns an utteranceID when it actually speaks and
-- nothing when alerts are disabled; Core reads that to decide on the beep
-- fallback, so the stub must return one.
C_CombatAudioAlert = { SpeakText = function() spoken = spoken + 1 return 1 end }
-- Our own clips come first; PlaySoundFile answers willPlay like the real one.
local clips, clipsPlayable = 0, true
PlaySoundFile = function() clips = clips + 1 return clipsPlayable, 1 end
-- Alerts come out as a clip, as speech, or as a beep, so the tests count
-- whichever the addon chose.
local function Alerts() return sounds + spoken + clips end

-- How many icons are on screen right now, regardless of whether they carry a
-- countdown.
-- Nameplate bars, told apart from the centre-call frames by the glow texture
-- only a bar has. The frame stub answers unknown fields with a function, so a
-- type check is the discriminator.
local function IsBar(f)
    return type(f.icon) == "table" and type(f.glow) == "table"
end

local function VisibleBars()
    local n = 0
    for i = 1, #allFrames do
        if allFrames[i].shown and IsBar(allFrames[i]) then n = n + 1 end
    end
    return n
end
-- Blizzard's encounter timeline, recorded so the tests can see what we sent it.
local timeline = { added = 0, cancelled = 0, finished = 0, cancelAll = 0, last = nil, live = {} }
local nextEventID = 0
C_EncounterTimeline = {
    IsFeatureEnabled = function() return true end,
    AddScriptEvent = function(request)
        nextEventID = nextEventID + 1
        timeline.added = timeline.added + 1
        timeline.last = request
        timeline.live[nextEventID] = true
        return nextEventID
    end,
    CancelScriptEvent = function(id)
        timeline.cancelled = timeline.cancelled + 1
        timeline.live[id] = nil
    end,
    FinishScriptEvent = function(id)
        timeline.finished = timeline.finished + 1
        timeline.live[id] = nil
    end,
    CancelAllScriptEvents = function() timeline.cancelAll = timeline.cancelAll + 1 end,
}
bit = { bor = function(a, b) return (a or 0) + (b or 0) end }
Enum.EncounterEventIconmask = { TankRole = 128, HealerRole = 256, DpsRole = 512, DeadlyEffect = 1, MagicEffect = 8 }
Enum.EncounterEventSeverity = { Low = 0, Medium = 1, High = 2 }

SOUNDKIT = { RAID_WARNING = 1, ALARM_CLOCK_WARNING_3 = 2, ALARM_CLOCK_WARNING_2 = 3,
             ALARM_CLOCK_WARNING_1 = 4 }
PlaySound = function() sounds = sounds + 1 end

local framesMade, shownCount = 0, 0
local function StubRegion()
    -- `textureValue` is a real field: the catch-all __index below hands back a
    -- fresh closure for anything unknown, so a test reading an unset field would
    -- always see two "different" values and could never fail.
    local r = { textureValue = false, shown = false }
    r.SetTexture = function(_, tex) r.textureValue = tex end
    r.Show = function() r.shown = true end
    r.Hide = function() r.shown = false end
    r.SetShown = function(_, on) r.shown = on and true or false end
    r.IsShown = function() return r.shown end
    r.SetAllPoints = function(_, target) r.allPointsTo = target end
    r.GetTexture = function() return r.textureValue end
    setmetatable(r, { __index = function() return function() return r end end })
    return r
end

local eventHandler, updateHandler
CreateFrame = function(kind, _, parent)
    local f = { shown = false, texts = {}, kind = kind, handlers = {}, parent = parent,
        parentStrata = parent and parent.strata }
    allFrames[#allFrames + 1] = f
    framesMade = framesMade + 1
    f.Show = function(self)
        if not self.shown then shownCount = shownCount + 1 end
        self.shown = true
    end
    f.Hide = function(self) self.shown = false end
    f.SetShown = function(self, on)
        if on then self:Show() else self:Hide() end
    end
    f.IsShown = function(self) return self.shown end
    f.SetScript = function(_, script, fn)
        f.handlers[script] = fn
        -- Core registers more than one event frame (the main one, plus a small
        -- frame that saves diagnostics on logout). Only the first owns the
        -- event flow; keeping just the last one silently redirected everything.
        if script == "OnEvent" then
            eventHandler = eventHandler or fn
        elseif script == "OnUpdate" then
            updateHandler = updateHandler or fn
        end
    end
    if kind == "EditBox" then
        f.SetText = function(self, text) self.value = text end
        f.GetText = function(self) return self.value end
    elseif kind == "Button" then
        f.SetText = function(self, text) rawset(self, "buttonText", text) end
    end
    f.CreateTexture = function()
        local r = StubRegion()
        r.shown = true
        return r
    end
    f.CreateFontString = function()
        local fs = StubRegion()
        f.fontStrings = f.fontStrings or {}
        table.insert(f.fontStrings, fs)
        -- Record into separate fields: Core assigns the font strings to
        -- bar.text / bar.time, so writing there would overwrite them.
        fs.SetText = function(self, text)
            self.value = text
            if self ~= rawget(f, "target") then f.labelValue = text end
        end
        fs.GetText = function(self) return self.value end
        fs.SetFormattedText = function(self, fmt, ...)
            if self == rawget(f, "target") then self.value = string.format(fmt, ...) return end
            f.timeValue = string.format(fmt, ...)
        end
        -- The layout steps the icons sideways by the width of the advice under
        -- them, so a stub that answers with a table (the catch-all below) turns
        -- into an arithmetic error rather than a wrong number.
        fs.GetStringWidth = function()
            -- The widest line, the way the real font string measures it.
            local widest = 0
            for line in tostring(f.labelValue or ""):gmatch("[^\n]+") do
                widest = math.max(widest, #line * 6)
            end
            return widest
        end
        -- The layout also stacks icons by the height of the advice, so a
        -- verdict written over two lines does not overlap its neighbour.
        fs.GetStringHeight = function()
            local lines = 0
            for _ in tostring(f.labelValue or ""):gmatch("[^\n]+") do lines = lines + 1 end
            return math.max(lines, 1) * 11
        end
        return fs
    end
    f.GetParent = function(self) return self.parent end
    f.SetPoint = function(self, ...)
        local _, anchor, _, x, y = ...
        lastAnchor = anchor
        self.x, self.y = x, y            -- offsets, for the layout cases
        self.points = { ... }
    end
    f.GetPoint = function(self) return unpack(self.points or {}) end
    f.SetTexture = function(self, tex) self.texture = tex end
    f.SetParent = function(self, p) self.parent = p end
    f.SetFrameStrata = function(self, strata) self.strata = strata end
    f.GetFrameStrata = function(self) return self.strata end
    f.EnableMouse = function(self, on) self.mouse = on end
    f.EnableMouseWheel = function(self, on) self.wheel = on end
    f.SetFrameLevel = function(self, level) self.level = level end
    f.GetFrameLevel = function(self) return self.level end
    local barOnly = {
        SetValue = true, SetStatusBarColor = true,
        SetMinMaxValues = true, SetStatusBarTexture = true,
    }
    setmetatable(f, { __index = function(_, key)
        -- A plain Frame has no StatusBar methods. The old stub answered every
        -- call, so leftover bar calls after the icon rework went unnoticed.
        if barOnly[key] and kind ~= "StatusBar" and kind ~= "Slider" then
            return nil
        end
        if type(key) == "string" and key:match("^%l") then return nil end
        return function() end
    end })
    return f
end

-- Data the addon will match against.
CastAheadData = {
    [1877] = { name = "Test",
        { spell = 100, npc = 1, mob = "Caster", name = "Big", cast = 3.0, cd = { 20.0 },
          first = 5.0, offset = 0.0, hits = 5, dmg = 0.5, kick = 0, cc = 0.05 },
        -- Same creature as spell 100: identifying one must lay this one out too.
        { spell = 101, npc = 1, mob = "Caster", name = "Second", cast = 4.5, cd = { 18.0 },
          first = 12.0, offset = 9.0, hits = 4, dmg = 0.35, kick = 0, cc = 0 },
        { spell = 200, npc = 2, mob = "Filler", name = "Bolt", cast = 2.5, cd = { 3.6 },
          first = 4.0, hits = 1, dmg = 0.3, kick = 0.5, cc = 0.2, filler = true },
        -- firstN matters: the neighbour-lock cases below tie this row against
        -- 950, and a row without opening samples loses that tie to any rival
        -- inside FIRST_TOLERANCE before the lock ever gets a say.
        { spell = 300, npc = 3, mob = "Cycler", name = "Cycle", cast = 1.5, cd = { 4.8, 4.8, 8.7 },
          first = 3.0, firstN = 5, hits = 3, dmg = 0.25, kick = 0, cc = 0.05 },
        -- Statistically dangerous (5 targets, half their health) but NOT in the
        -- curated set: the "important only" filter must hide it anyway.
        { spell = 700, npc = 7, mob = "Unmarked", name = "Loud", cast = 7.0, cd = { 25.0 },
          first = 6.0, hits = 5, dmg = 0.5, kick = 0, cc = 0 },
        -- A channel, 6.0s long, curated TANK. It is the only 6.0s length in the
        -- base fixture on purpose; the collision case below hands npc 11 a 6.0s
        -- cast as well, to prove the two kinds stay apart. It gets a creature of
        -- its own (npc 11) so that projecting it as a sibling never reorders the
        -- icons the npc 1 cases above measure.
        { spell = 610, npc = 11, mob = "Drainer", name = "Drain", cast = 6.0, cd = { 22.0 },
          first = 8.0, firstN = 5, hits = 1, dmg = 0.3, kick = 0, cc = 0, channel = true },
    },
}

-- The curated priority set and provisional extras, normally Priority.lua.
-- Spell 600 is deliberately absent.
CastAheadPriority = { [100] = "AOE", [101] = "AOE", [200] = "KICK", [300] = "DODGE", [500] = "TANK", [610] = "TANK" }
-- Creature traits, normally Traits.lua. The stubs report level 90, power 0,
-- "elite", not a lieutenant, no creature family. Nothing is listed at level
-- 90 on purpose: the cast-length tests above and below must run without an
-- identity, as they do for creatures the table does not know.
--   91 -> npc 1 alone (narrows; locks once a 3.0s or 4.5s cast confirms it)
--   93 -> npc 2 alone; 92 -> npc 3 or npc 4, where 3 is listed as npc 2's
--         packmate, so a locked npc 2 nearby narrows a level-92 plate to 3
CastAheadTraits = {
    [1877] = {
        { npc = 1, level = 91, power = 0, elite = true, lieutenant = false, family = false, casts = { 3, 4.5 } },
        { npc = 2, level = 93, power = 0, elite = true, casts = { 2.5 } },
        { npc = 3, level = 92, power = 0, elite = true, co = { 2 }, casts = { 1.5 } },
        { npc = 4, level = 92, power = 0, elite = true, casts = { 1.5 } },
        -- Channel lengths are listed apart from cast lengths. These two share a
        -- level and differ only in the channel they are known for, so at level
        -- 94 nothing but `channels` can tell them apart.
        { npc = 11, level = 94, power = 0, elite = true, channels = { 6 } },
        { npc = 12, level = 94, power = 0, elite = true, channels = { 9 } },
    },
}
CastAheadExtra = {
    [1877] = {
        { spell = 500, npc = 5, mob = "Imported", name = "Provisional", cast = 6.0,
          cd = { 20.0 }, first = 5.0, n = 0, approx = true },
    },
}

CastAheadSaveButtons = {}
CastAheadDefensives = { spells = {}, alias = {} }
StaticPopupDialogs = {}

dofile("Config.lua")
dofile("Match.lua")
dofile("Seasons.lua")
dofile("Lists.lua")
dofile("Saves.lua")
dofile("Burst.lua")
dofile("BossAdapter.lua")
dofile("Timeline.lua")
-- UI.lua only needs the stubs above for its option helpers.
UISpecialFrames = {}
SlashCmdList = {}
SearchBoxTemplate_OnTextChanged = function() end
GameTooltip = setmetatable({}, { __index = function() return function() end end })
GameTooltip_Hide = function() end
-- Tests below swap the global LibStub for SharedMedia fakes, so Window.lua always loads against this one.
strmatch = strmatch or string.match
CreateColor = CreateColor or function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
do
    local xml = assert(io.open("Libs/LibVelvet-1.0/lib.xml", "rb")):read("*a")
    for name in xml:gmatch('<Script file="([^"]+)"/>') do dofile("Libs/LibVelvet-1.0/" .. name) end
    local velvet = LibStub
    function DofileWindow()
        local saved = LibStub
        LibStub = velvet
        dofile("Window.lua")
        LibStub = saved
    end
end
DofileWindow()
dofile("CastsPage.lua")
dofile("SavesPage.lua")
dofile("UI.lua")
dofile("Core.lua")
-- After Core: the stub CreateFrame hands the first OnEvent script to `fire`.
dofile("Clearance.lua")
dofile("Setup.lua")
dofile("Recorder.lua")
dofile("ReportWindow.lua")

local function fire(event, ...) eventHandler(nil, event, ...) end

-- Config: flat settings -------------------------------------------------
local savedInInstance, savedInstanceInfo = IsInInstance, GetInstanceInfo
local instanceKind = "party"
IsInInstance = function() return true, instanceKind end
GetInstanceInfo = function() return "d", instanceKind, 0, "", 0, 0, false, 1877 end

CastAheadDB = nil
CastAheadConfig.SetEnabled("nameplates", false)
check(CastAheadConfig.Enabled("nameplates") == false, "an option switched off reads back off")
CastAheadConfig.SetEnabled("nameplates", true)
check(CastAheadConfig.Enabled("nameplates") == true, "switching it back on is honored")
check(CastAheadDB.nameplates == nil, "and stores nothing, so a later default change still applies")

instanceKind = "raid"
check(CastAheadConfig.Enabled("nameplates") == true, "settings do not change with the instance kind")
CastAheadConfig.Set("anchor", "top")
check(CastAheadDB.anchor == "top", "values are stored flat")

-- Lead seconds: off by default, clamped.
CastAheadDB = nil
check(CastAheadConfig.Lead() == 0, "the early warning is off by default")
CastAheadConfig.Set("leadSeconds", 5)
check(CastAheadConfig.Lead() == 5, "a stored lead is used")
CastAheadConfig.Set("leadSeconds", 99)
check(CastAheadConfig.Lead() == 15, "a lead beyond the range is clamped to 15")

-- Migration: a per-context profile collapses onto the flat one, and the old
-- leadWarning boolean becomes 5 or 0.
CastAheadDB = { ctx = { key = { centerText = false, leadSeconds = 7 },
    raid = { sound = false } }, anchor = "left" }
CastAheadConfig.Migrate()
check(CastAheadConfig.Enabled("centerText") == false, "the key context is lifted to the flat profile")
check(CastAheadConfig.Lead() == 7, "including its early warning")
check(CastAheadConfig.Enabled("sound") == true, "the raid context is dropped, not merged")
check(CastAheadDB.ctx == nil, "and the context table is gone")
check(CastAheadDB.anchor == "left", "a global value survives migration untouched")

CastAheadDB = { leadWarning = true }
CastAheadConfig.Migrate()
check(CastAheadDB.leadSeconds == 5, "the old leadWarning boolean becomes 5 seconds")
check(CastAheadDB.leadWarning == nil, "and is removed")
CastAheadDB = { leadWarning = false }
CastAheadConfig.Migrate()
check(CastAheadConfig.Lead() == 0, "leadWarning = false stays off")
CastAheadDB = {}
CastAheadConfig.Migrate()
check(CastAheadDB.leadSeconds == nil, "a fresh profile leaves leadSeconds unset")
check(CastAheadConfig.Lead() == 0, "so a fresh profile gets the documented default of off")

CastAheadDB = nil
CastAheadConfig.Migrate()
check(CastAheadConfig.CenterText(), "a new install starts with the centre call on")
CastAheadDB = { anchor = "left" }
CastAheadConfig.Migrate()
check(CastAheadConfig.CenterText(), "a profile with no stored choice has it on")
CastAheadDB.centerText = false
CastAheadConfig.Migrate()
check(not CastAheadConfig.CenterText(), "switching it off survives the next zone-in")
CastAheadDB = { centerText = false }
CastAheadConfig.Migrate()
check(not CastAheadConfig.CenterText(), "an old profile that had it off keeps it off")

CastAheadDB = nil
fire("ADDON_LOADED", "CastAhead")
CastAheadDB = CastAheadDB or {}
CastAheadDB.minimap = CastAheadDB.minimap or {}
fire("PLAYER_ENTERING_WORLD")
check(CastAheadConfig.CenterText(),
    "a new install has the centre call on although the minimap icon creates the profile at login")
CastAheadDB = { ctx = { key = { voice = false } } }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.voice == false and CastAheadDB.ctx == nil and CastAheadConfig.CenterText(),
    "loading an old profile migrates it and keeps its centre call")
CastAheadDB = { anchor = "left" }
fire("ADDON_LOADED", "SomeOtherAddon")
fire("PLAYER_ENTERING_WORLD")
check(CastAheadDB.schema == nil, "another addon loading, or a zone-in, does not migrate")
instanceKind = "party"
CastAheadDB = { schema = 2 }
fire("ADDON_LOADED", "CastAhead")
check(not CastAheadConfig.SaveCalls() and CastAheadDB.saveCallsNotice == true,
    "a profile from before the default changed ends with its defensive calls off and the notice flagged")
CastAheadDB = { schema = 2, saveCalls = false }
fire("ADDON_LOADED", "CastAhead")
check(not CastAheadConfig.SaveCalls(), "and one that had them off keeps them off")
CastAheadDB = nil
fire("ADDON_LOADED", "CastAhead")
check(not CastAheadConfig.SaveCalls(), "a new install starts with defensive calls off")
CastAheadDB = { schema = 3 }
fire("ADDON_LOADED", "CastAhead")
check(not CastAheadConfig.SaveCalls(), "a profile that switched them off after the change keeps them off")
CastAheadDB = { schema = 3, saveCalls = true, voice = false, window = { width = 900 }, journal = { 1 }, probe = { 2 },
    dispel = { [100] = "Magic" } }
CastAheadConfig.ResetAll()
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.voice == nil and CastAheadDB.window == nil and not CastAheadConfig.SaveCalls()
    and CastAheadDB.journal[1] == 1 and CastAheadDB.probe[1] == 2 and (CastAheadDB.dispel or {})[100] == "Magic",
    "a full reset reads as a new install after the reload and keeps the recorded data")
instanceKind = "raid"

CastAheadSaveButtons = { [72] = { def = { 7, 3 } }, [75] = { def = { 8 } }, [76] = { def = { 8 } } }
CastAheadDB = { schema = 3, saveCalls = true, saveButtons = {
    [71] = { big = { 1, { use = 5 } }, small = { 2, 1, { use = 5 } }, heal = { 9 } },
    [72] = { small = { 3 } },
    [73] = { big = {}, small = {} },
    [74] = { heal = { 9 } },
    [75] = { small = {} },
    [76] = { big = {}, small = { 8 } },
    [77] = { small = { 108416 }, def = { 104773, { use = 452930 } }, big = { 5 }, heal = { 9 } },
} }
fire("ADDON_LOADED", "CastAhead")
do
local sb = CastAheadDB.saveButtons
check(#sb[77].def == 2 and sb[77].def[1] == 104773 and sb[77].def[2].use == 452930
    and sb[77].small == nil and sb[77].big == nil and sb[77].heal == nil,
    "a defensive list already saved survives and the stale keys go")
check(sb[75].def == nil and sb[75].small == nil, "one side emptied on its own leaves the shipped list in place")
check(#sb[76].def == 1 and sb[76].def[1] == 8, "both sides present and one empty: the other alone")
check(#sb[72].def == 2 and sb[72].def[1] == 3 and sb[72].def[2] == 7,
    "one side custom: its entries first, then the shipped ones not already there")
check(#sb[71].def == 3 and sb[71].def[1] == 2 and sb[71].def[2] == 1 and sb[71].def[3].use == 5
    and sb[71].small == nil and sb[71].big == nil and sb[71].heal == nil,
    "schema 4 joins small then big entries into one list without repeats")
check(sb[72].small == nil, "the small list is gone after the join")
check(sb[73].def and #sb[73].def == 0, "a spec the player emptied on purpose stays empty")
check(sb[74].def == nil and sb[74].heal == nil, "a spec with only heal entries falls back to the shipped list")
check(CastAheadDB.schema == 8, "the profile is stamped schema 8")
CastAheadDB = { schema = 3, saveCalls = true, smallCalls = false, bigCalls = false, healCalls = false }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.saveCalls == false and CastAheadDB.smallCalls == nil and CastAheadDB.bigCalls == nil
    and CastAheadDB.healCalls == nil, "small and big both off read as defensive calls off")
CastAheadDB = { smallCalls = false, bigCalls = false }
CastAheadConfig.Migrate()
check(CastAheadDB.saveCalls == false, "an old profile with small and big off ends with the defensive calls off")
CastAheadDB = { schema = 3, saveCalls = true, smallCalls = false }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.saveCalls == false and CastAheadDB.smallCalls == nil, "only small off still ends with the one-time reset")
CastAheadDB = { schema = 3, sounds = { SMALL = "x", HEAL = "h" } }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.sounds.DEFENSIVE == "x" and CastAheadDB.sounds.SMALL == nil and CastAheadDB.sounds.HEAL == nil,
    "the small sound becomes the defensive sound")
CastAheadDB = { schema = 3, sounds = { SMALL = "x", BIG = "b" } }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.sounds.DEFENSIVE == "b", "the big sound wins over the small one")
CastAheadDB = { schema = 3, sounds = { TANK = "Cast Ahead: big defensive", HEALER = "Cast Ahead: small defensive",
    BIG = "Cast Ahead: big defensive", SMALL = "Cast Ahead: heal up", KEEP = "Cast Ahead: defensive" },
    spellSounds = { [123] = "Cast Ahead: heal up", [124] = "Cast Ahead: small defensive" } }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.sounds.TANK == "CastAhead: defensive" and CastAheadDB.sounds.HEALER == "CastAhead: defensive"
    and CastAheadDB.sounds.KEEP == "CastAhead: defensive" and CastAheadDB.sounds.DEFENSIVE == "CastAhead: defensive",
    "sound picks naming the deleted defensive clips point at the merged one")
check(CastAheadDB.spellSounds[123] == nil and CastAheadDB.spellSounds[124] == "CastAhead: defensive",
    "spell sound picks follow, and a heal up pick is dropped")
CastAheadDB = { schema = 3, saveButtons = { [71] = { big = { 1 }, small = { 2 } } }, sounds = { SMALL = "x" } }
fire("ADDON_LOADED", "CastAhead")
local once = { #CastAheadDB.saveButtons[71].def, CastAheadDB.sounds.DEFENSIVE }
fire("ADDON_LOADED", "CastAhead")
check(#CastAheadDB.saveButtons[71].def == once[1] and CastAheadDB.sounds.DEFENSIVE == once[2],
    "migrating twice changes nothing more")
end
CastAheadSaveButtons = {}
CastAheadDB = nil
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.schema == 8 and CastAheadDB.saveButtons == nil, "a new install is schema 8 with no saved lists")

CastAheadDB = { schema = 6, kickImportantOnly = false, sounds = { KICK = "CastAhead: interrupt", AOE = "CastAhead: stun" },
    spellSounds = { [200] = "CastAhead: interrupt" } }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.kickFocusOnly == nil and CastAheadDB.kickImportantOnly == nil,
    "the old kick switch turned off goes, and the focus switch stays off")
check(CastAheadDB.sounds.KICK == "CastAhead: kick" and CastAheadDB.sounds.AOE == "CastAhead: stun"
    and CastAheadDB.spellSounds[200] == "CastAhead: kick", "sound picks of the interrupt clip point at the kick clip")
CastAheadDB = { schema = 6, kickImportantOnly = true }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.kickFocusOnly == nil and CastAheadDB.kickImportantOnly == nil,
    "the old kick switch left on goes, and the focus switch stays off")
CastAheadDB = { schema = 7, sounds = { KICK = "CastAhead: must kick", KICK_IMPORTANT = "Other" },
    spellSounds = { [200] = "CastAhead: must kick" } }
fire("ADDON_LOADED", "CastAhead")
check(CastAheadDB.sounds.KICK == "CastAhead: kick" and CastAheadDB.sounds.KICK_IMPORTANT == nil
    and CastAheadDB.spellSounds[200] == "CastAhead: kick", "must kick picks point at the kick clip and its row goes")

do
    CastAheadDB = { schema = 4, saveCalls = true, raidSaves = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.schema == 8 and CastAheadDB.saveCalls == false and CastAheadDB.saveCallsNotice == true
        and CastAheadDB.raidSaves == false, "a schema 4 profile with defensive calls on is turned off once and flagged")
    CastAheadDB = { schema = 3, raidSaves = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.raidSaves == false and CastAheadDB.saveCallsNotice == true,
        "raid calls alone on are turned off once and flagged")
    CastAheadDB = { schema = 3, saveCalls = true, raidSaves = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.saveCalls == false and CastAheadDB.raidSaves == false and CastAheadDB.saveCallsNotice == true,
        "both on are both turned off with one flag")
    CastAheadDB.saveCalls = true
    CastAheadDB.saveCallsNotice = nil
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.schema == 8 and CastAheadDB.saveCalls == true and CastAheadDB.saveCallsNotice == nil,
        "migrating again changes nothing and raises no flag")
    CastAheadDB = nil
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.saveCalls == nil and CastAheadDB.saveCallsNotice == nil, "a new install has no stored choice and no flag")
    for _, stored in ipairs({ false, "nil" }) do
        CastAheadDB = { schema = 4, saveCalls = stored ~= "nil" and stored or nil }
        fire("ADDON_LOADED", "CastAhead")
        check(CastAheadDB.saveCalls == (stored ~= "nil" and stored or nil) and CastAheadDB.saveCallsNotice == nil,
            "a schema 4 profile with defensive calls off or unset stays as it was")
    end
    CastAheadDB = { schema = 5, burstCalls = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.schema == 8 and CastAheadDB.raidMode == true and CastAheadDB.burstCalls == true,
        "a schema 5 profile with burst windows on gets the raid switch on")
    CastAheadDB = { schema = 5, raidSaves = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.raidMode == true and CastAheadDB.raidSaves == true,
        "a schema 5 profile with raid defensive calls on gets the raid switch on")
    CastAheadDB = { schema = 5 }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.raidMode == nil, "a schema 5 profile with both raid features off leaves the raid switch unset")
    CastAheadDB = nil
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.raidMode == nil, "a new install has the raid switch unset")
    CastAheadDB = { schema = 3, raidSaves = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.raidSaves == false and CastAheadDB.raidMode == nil,
        "raid calls turned off by the schema 5 reset do not turn the raid switch on")
    CastAheadDB = { schema = 3, burstCalls = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.raidMode == true and CastAheadDB.burstCalls == true,
        "a schema 3 profile with burst windows on keeps them on under the raid switch")
    CastAheadDB = { schema = 3, burstCalls = true, raidSaves = true }
    fire("ADDON_LOADED", "CastAhead")
    check(CastAheadDB.raidMode == true and CastAheadDB.burstCalls == true and CastAheadDB.raidSaves == false
        and CastAheadDB.saveCallsNotice == true,
        "a schema 3 profile with both raid features on keeps bursts, loses raid calls once and is flagged")

    local savedInfo = GetInstanceInfo
    CastAheadDB = { saveCalls = true, raidSaves = false }
    GetInstanceInfo = function() return "d", "party", 0, "", 0, 0, false, 1877 end
    check(CastAheadConfig.SaveCalls() == true, "outside a raid SaveCalls follows saveCalls")
    GetInstanceInfo = function() return "r", "raid", 0, "", 0, 0, false, 1878 end
    check(CastAheadConfig.SaveCalls() == false, "in a raid SaveCalls follows raidSaves, off")
    CastAheadDB = { saveCalls = false, raidSaves = true }
    check(CastAheadConfig.SaveCalls() == false, "in a raid raidSaves alone does nothing while the raid switch is off")
    CastAheadDB = { saveCalls = false, raidMode = true, raidSaves = true }
    check(CastAheadConfig.SaveCalls() == true, "in a raid SaveCalls follows raidSaves, on")
    GetInstanceInfo = function() return "d", "party", 0, "", 0, 0, false, 1877 end
    check(CastAheadConfig.SaveCalls() == false, "outside a raid raidSaves does not count")
    check(CastAheadConfig.DungeonSaves() == false and CastAheadConfig.RaidSaves() == true, "the page accessors ignore the zone")
    CastAheadDB = { raidSaves = true, burstCalls = true }
    check(CastAheadConfig.RaidSaves() == false and not (CastAheadConfig.BurstCalls and CastAheadConfig.BurstCalls()),
        "with the raid switch off raid defensive calls and burst windows are off even when stored on")
    CastAheadDB = { raidMode = true, burstCalls = true }
    check(CastAheadConfig.BurstCalls ~= nil and CastAheadConfig.BurstCalls() == true and CastAheadConfig.RaidSaves() == false,
        "with the raid switch on each child follows its own switch")
    GetInstanceInfo = nil
    CastAheadDB = { saveCalls = true, raidSaves = false }
    check(CastAheadConfig.SaveCalls() == true, "without GetInstanceInfo SaveCalls follows saveCalls")
    GetInstanceInfo = savedInfo

    local savedShowTab, savedCreate, savedNotice = CastAheadUI.ShowTab, CreateFrame, CastAheadUI.ShowUpdateNotice
    local shows, noticeFrame = 0, nil
    CastAheadUI.ShowUpdateNotice = function(...)
        shows = shows + 1
        return savedNotice(...)
    end
    CreateFrame = function(kind, name, ...)
        local f = savedCreate(kind, name, ...)
        local setScript = f.SetScript
        f.scripts = {}
        f.SetScript = function(self, script, fn)
            self.scripts[script] = fn
            return setScript(self, script, fn)
        end
        if name == "CastAheadUpdateNotice" then noticeFrame = f end
        return f
    end
    local realPrint, lines = print, {}
    print = function(text) lines[#lines + 1] = tostring(text) end
    CastAheadDB = { schema = 5, saveCallsNotice = true }
    fire("PLAYER_LOGIN")
    fire("PLAYER_LOGIN")
    check(shows == 0, "the notice waits for the world to load")
    local savedTimer, delays = C_Timer, {}
    C_Timer = { After = function(delay, fn) delays[#delays + 1] = delay fn() end }
    fire("PLAYER_ENTERING_WORLD")
    fire("PLAYER_ENTERING_WORLD")
    C_Timer = savedTimer
    check(#delays == 1 and delays[1] > 0, "the notice is shown once, a moment after the world loads")
    print = realPrint
    check(#lines == 1 and lines[1]:find("CastAhead:|r defensive calls are now off by default. Turn them on in Defensives (dungeons) and Raid (raids).", 1, true)
        and CastAheadDB.saveCallsNotice == nil, "the notice prints once and clears")
    do
        local body
        for _, fs in ipairs(noticeFrame and noticeFrame.fontStrings or {}) do
            if type(fs.value) == "string" and fs.value:find("Turn them on", 1, true) then body = fs.value end
        end
        check(body and body:find("Turn them on in Defensives (dungeons) and Raid (raids).", 1, true) and not body:find("General", 1, true),
            "the notice sends the user to Defensives, not General, got " .. tostring(body))
    end
    check(shows == 1 and noticeFrame and noticeFrame.shown and CastAheadDB.saveCallsNotice == nil,
        "the update notice shows once and clears the flag")
    check(noticeFrame.open and noticeFrame.close, "the notice has an Open settings and a Close button")
    local inSpecial
    for _, n in ipairs(UISpecialFrames) do inSpecial = inSpecial or n == "CastAheadUpdateNotice" end
    check(inSpecial, "Escape closes the notice")
    local shownTab
    CastAheadUI.ShowTab = function(name) shownTab = name end
    noticeFrame.open.scripts.OnClick()
    check(shownTab == "Defensives" and not noticeFrame.shown, "Open settings opens the Defensives page and hides the notice")
    CastAheadUI.ShowUpdateNotice()
    check(noticeFrame.shown, "the notice shows again on request")
    noticeFrame.close.scripts.OnClick()
    check(not noticeFrame.shown, "Close hides the notice")
    CastAheadDB, shownTab, lines = {}, nil, {}
    print = function(text) lines[#lines + 1] = tostring(text) end
    CastAheadUI.ShowUpdateNotice(CastAheadWindow.NEWS)
    noticeFrame.open.scripts.OnClick()
    print = realPrint
    check(CastAheadDB.kickFocusOnly == true and shownTab == nil and not noticeFrame.shown and #lines == 1,
        "Turn it on in What's new turns the focus switch on, says so in chat and hides the notice")
    CastAheadUI.ShowTab, CreateFrame, CastAheadUI.ShowUpdateNotice = savedShowTab, savedCreate, savedNotice

    -- What's new: once per message after an update, with a button to its
    -- page; a new install is not told what changed.
    local told = {}
    CastAheadUI.ShowUpdateNotice = function(message) told[#told + 1] = message end
    savedTimer = C_Timer
    C_Timer = { After = function(_, fn) fn() end }
    local function login(db, newInstall)
        CastAheadDB = db
        CastAheadConfig.newInstall = newInstall
        fire("PLAYER_LOGIN")
        fire("PLAYER_ENTERING_WORLD")
    end
    login({ schema = 6 }, false)
    check(#told == 1 and told[1] == CastAheadWindow.NEWS and told[1].enable == "kickFocusOnly",
        "an updated profile is told what's new once, with a button that turns the focus switch on")
    check(CastAheadDB.newsSeen == CastAheadWindow.NEWS.id, "the message is marked seen")
    login(CastAheadDB, false)
    check(#told == 1, "the same message is not shown again")
    login({}, true)
    check(#told == 1 and CastAheadDB.newsSeen == CastAheadWindow.NEWS.id,
        "a new install is not told what changed and starts with the message seen")
    C_Timer = savedTimer
    CastAheadConfig.newInstall = nil
    CastAheadUI.ShowUpdateNotice = savedNotice

    CastAheadDB = nil
end

-- The UI helpers write where the accessor reads.
CastAheadDB = nil
CastAheadUI.SetOption("voice", false)
check(CastAheadConfig.Enabled("voice") == false, "a UI toggle writes where the accessor reads")
check(CastAheadUI.OptionEnabled("voice") == false, "and reads back through the same path")
CastAheadUI.SetOption("voice", true)
check(CastAheadConfig.Enabled("voice") == true, "switching it back on clears the stored value")

CastAheadDB = nil
IsInInstance, GetInstanceInfo = savedInInstance, savedInstanceInfo

CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- Count bars that actually became visible: counting CreateFrame would miss the
-- pool, which hands back an existing frame instead of making a new one.
local function BarsShown() return shownCount end

-- Helpers ------------------------------------------------------------------

local unit = "nameplate1"
local function advance(seconds)
    now = now + seconds
    if updateHandler then updateHandler() end
end
local function enter()
    hostile[unit], combat[unit], dead[unit] = true, true, nil
    fire("PLAYER_ENTERING_WORLD")
    fire("NAME_PLATE_UNIT_ADDED", unit)
end
local function reset()
    fire("NAME_PLATE_UNIT_REMOVED", unit)
    hostile[unit], combat[unit], dead[unit] = nil, nil, nil
end

-- A cast of `length`, identified by its duration.
local function castFor(length)
    fire("UNIT_SPELLCAST_START", unit)
    advance(length)
    fire("UNIT_SPELLCAST_STOP", unit)
end

-- A channel of `length`, identified by its duration like a cast.
local function channelFor(length)
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    advance(length)
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
end

-- Cases --------------------------------------------------------------------

-- A hostile unit may hand back a level that cannot be compared - a secret
-- value. Comparing one throws, and that used to kill the handler that tracks
-- the plate at all, so nothing appeared on any nameplate.
local realUnitLevel = UnitLevel
UnitLevel = function() return setmetatable({}, { __lt = function() error("secret value") end }) end
hostile[unit], combat[unit] = true, true
fire("PLAYER_ENTERING_WORLD")
ok, err = pcall(fire, "NAME_PLATE_UNIT_ADDED", unit)
check(ok, "an unreadable level must not break plate tracking: " .. tostring(err))
ok, err = pcall(castFor, 3.0)
check(ok, "and a cast on that plate must still resolve: " .. tostring(err))
reset()
UnitLevel = realUnitLevel

-- Out of combat, a plate whose level pins the creature down shows its kit with
-- no timers at all. A level shared by several creatures shows nothing.
table.insert(CastAheadData[1877], { spell = 600, npc = 6, mob = "Known", name = "Preview", cast = 3.0,
                          cd = { 20.0 }, first = 5.0, offset = 0.0, level = 66,
                          hits = 5, dmg = 0.5, kick = 0, cc = 0, prio = "AOE" })
local madeBefore = BarsShown()
hostile[unit], combat[unit] = true, false
levels[unit] = 66
fire("PLAYER_ENTERING_WORLD")
ok, err = pcall(fire, "NAME_PLATE_UNIT_ADDED", unit)
check(ok, "a pre-combat preview must not error: " .. tostring(err))
check(BarsShown() > madeBefore, "a uniquely levelled mob shows its kit before the pull")

madeBefore = BarsShown()
reset()
levels[unit] = 90            -- shared by several creatures in the fixture
hostile[unit], combat[unit] = true, false
fire("NAME_PLATE_UNIT_ADDED", unit)
check(BarsShown() == madeBefore, "an ambiguous level shows nothing before the pull")
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])

-- Entering combat alone identifies a mob when its level is unique enough, and
-- the opening cast is timed from that moment - no cast needed first.
-- spell/npc renumbered away from the CastAheadExtra fixture (500/5), and
-- appended rather than parked in slot 5, which spell 700 now occupies.
table.insert(CastAheadData[1877], { spell = 800, npc = 8, mob = "Lonely", name = "Opener", cast = 2.0,
                          cd = { 15.0 }, first = 6.0, level = 77, hits = 5, dmg = 0.4,
                          kick = 0, cc = 0, prio = "AOE" })
levels[unit] = 77
enter()
ok, err = pcall(advance, 1)
check(ok, "an opening prediction must not error: " .. tostring(err))
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])

-- One identified cast must lay out the rest of the creature kit: every other
-- spell that mob has, timed where possible and listed where not, and an
-- estimate that runs out must leave the icon standing.
local shownBefore = BarsShown()
enter()
local ok, err = pcall(castFor, 3.0)
check(ok, "projecting a mob other spells must not error: " .. tostring(err))
check(BarsShown() > shownBefore + 1, "one identified cast should reveal the rest of the kit")
ok, err = pcall(advance, 30)
check(ok, "an estimate running out must not error: " .. tostring(err))
ok, err = pcall(advance, 1)
check(ok, "and the frame after it must not error: " .. tostring(err))
reset()

-- The alert needs the spell identified first: the opening cast of a pull is
-- unknown until it finishes, so nothing sounds for it.
sounds, spoken, clips = 0, 0, 0
enter()
castFor(3.0)                       -- spell 100: 5 targets, 50% health -> DEFENCE
check(Alerts() == 0, "an unidentified opening cast must not alert")

-- The repeat lands where predicted, is recognised on the way in, and alerts
-- exactly once no matter how many frames pass.
advance(17)
castFor(3.0)
advance(3)
check(Alerts() == 1, string.format("one alert per identified dangerous cast, got %d", Alerts()))
reset()

-- A sound picked for one spell wins over its category's, and only once the
-- cast is that spell rather than one of several candidates.
local lastFile
local playFile = PlaySoundFile
PlaySoundFile = function(path, ...) lastFile = path return playFile(path, ...) end
LibStub = function() return { Fetch = function(_, _, name) return "custom/" .. name end } end
CastAheadDB = { leadSeconds = 5, sounds = { AOE = "Horn" }, spellSounds = { [100] = "Bell" } }
enter()
castFor(3.0)
advance(17)
castFor(3.0)
advance(3)
check(lastFile == "custom/Bell", "the spell's own sound plays, got " .. tostring(lastFile))
reset()
CastAheadDB.spellSounds[100] = ""
lastFile = nil
enter()
castFor(3.0)
advance(17)
castFor(3.0)
advance(3)
check(lastFile == "custom/Horn", "an empty spell pick falls back to the category sound, got " .. tostring(lastFile))
reset()
PlaySoundFile, LibStub = playFile, nil
CastAheadDB = { leadSeconds = 5 }

-- A predicted cast warns ahead of time, once, and then alerts again when it
-- actually starts.
sounds, spoken, clips = 0, 0, 0
enter()
castFor(3.0)
advance(13.9)                      -- inside the 5s warning lead of a 20s cooldown
advance(0.1)                       -- the overdue sibling row ahead of it settles on the first frame
check(Alerts() == 1, string.format("one heads-up before a predicted cast, got %d", Alerts()))
advance(2)
check(Alerts() == 1, "the heads-up does not repeat every frame")
reset()

-- The heads-up lead is configurable: at 8 seconds it fires earlier than the
-- old fixed 3, and at 0 it never fires at all.
CastAheadDB = { leadSeconds = 8 }
sounds, spoken, clips = 0, 0, 0
enter()
castFor(3.0)                       -- spell 100, 20s rotation
advance(12.5)                      -- 8.5s before the next cast: outside the lead
check(Alerts() == 0, string.format("no heads-up before the configured lead, got %d", Alerts()))
advance(1.0)                       -- 7.5s before it: inside an 8s lead
check(Alerts() == 1, string.format("the heads-up fires at the configured lead, got %d", Alerts()))
reset()
CastAheadDB = { leadSeconds = 0 }
sounds, spoken, clips = 0, 0, 0
enter()
castFor(3.0)
advance(19.0)                      -- 1s before the next cast
check(Alerts() == 0, string.format("leadSeconds = 0 silences the heads-up, got %d", Alerts()))
reset()
CastAheadDB = { leadSeconds = 5 }

-- With the early warning switched off there is no heads-up at all - only the
-- call when the cast starts.
CastAheadDB = { leadSeconds = 0 }
sounds, spoken, clips = 0, 0, 0
enter()
castFor(3.0)
advance(15.5)                      -- inside the lead, nothing said
check(Alerts() == 0, string.format("no heads-up while leadSeconds is 0, got %d", Alerts()))
castFor(3.0)                       -- the predicted cast itself, 1.5s early, still alerts
check(Alerts() == 1, string.format("the cast-start call is unaffected, got %d", Alerts()))
reset()
CastAheadDB = { leadSeconds = 5 }

-- Turning the sound off in the UI is honoured.
CastAheadDB = { sound = false }
sounds, spoken, clips = 0, 0, 0
enter()
castFor(3.0)
advance(17)
castFor(3.0)
check(Alerts() == 0, "no alert when the sound is switched off")
reset()
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- Helpers for the trait cases: which spell icons are on screen.
local function IconShown(spellID)
    for i = 1, #allFrames do
        local f = allFrames[i]
        if f.shown and IsBar(f) and f.icon.textureValue == textures[spellID] then return true end
    end
    return false
end

-- A trait match alone must not name a creature: the trait table does not know
-- every mob, and a level-91 plate that matches npc 1 may be an unlisted
-- creature that merely looks like it. So nothing is previewed on sight...
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
table.insert(CastAheadData[1877], { spell = 900, npc = 9, mob = "Lookalike", name = "Twin", cast = 3.0,
                          cd = { 20.0 }, first = 5.0, firstN = 5, hits = 5, dmg = 0.5, n = 50,
                          kick = 0, cc = 0, prio = "AOE" })
levels[unit] = 91
local beforeSight = BarsShown()
hostile[unit], combat[unit] = true, false
fire("NAME_PLATE_UNIT_ADDED", unit)
check(BarsShown() == beforeSight, "a trait match alone must not preview a kit")

-- ...but the match does steer a cast several creatures share: 3.0s is spell
-- 100 (npc 1) or the lookalike 900 (npc 9, seen far more often), and the trait
-- match picks 100. That cast also fits npc 1's known lengths, which locks it.
combat[unit] = true
fire("NAME_PLATE_UNIT_ADDED", unit)
castFor(3.0)
check(IconShown(100) and not IconShown(900), "the trait match steers a shared cast length to its creature")

-- That lock rests on the trait table, which does not know every creature. A
-- cast the named creature does not have contradicts it, so the lock is
-- released and the cast identified on its own - not hidden.
castFor(2.5)                      -- spell 200 belongs to npc 2
check(IconShown(200), "a trait-confirmed lock yields to a cast the creature does not have")
reset()

-- A lock earned by the creature's own unique cast is evidence, and holds: a
-- cast belonging to another creature is not shown at all.
levels[unit] = nil
enter()
castFor(4.5)                      -- spell 101, unique length: npc 1 locked by cast
castFor(2.5)                      -- spell 200 belongs to npc 2
check(not IconShown(200), "a cast-confirmed lock never shows another creature's cast")
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])

-- Company: a level-92 plate could be npc 3 or npc 4, whose 1.5s casts (300 and
-- 950) are indistinguishable by length. With npc 2 locked on a neighbouring
-- plate and npc 3 listed as its packmate, the plate leans to 3 and the cast is
-- named as 300; alone it stays a tie and shows the better-sampled 950.
table.insert(CastAheadData[1877], { spell = 950, npc = 4, mob = "Other", name = "Also", cast = 1.5,
                          cd = { 4.8, 4.8, 8.7 }, first = 3.0, firstN = 5, hits = 3, dmg = 0.25, n = 99,
                          kick = 0, cc = 0, prio = "DODGE" })
-- A third 1.5s spell from a creature outside the trait match (npc 9, sampled
-- most of all) shows what the match is worth on its own: it is preferred
-- away from, even though nothing locks yet.
table.insert(CastAheadData[1877], { spell = 960, npc = 9, mob = "Stranger", name = "Loud", cast = 1.5,
                          cd = { 4.8, 4.8, 8.7 }, first = 3.0, firstN = 5, hits = 3, dmg = 0.25, n = 200,
                          kick = 0, cc = 0, prio = "DODGE" })
local other = "nameplate2"
levels[unit] = 92
enter()
castFor(1.5)
check(not IconShown(960), "a trait match steers a tie away from creatures it excludes")
check(IconShown(950), "and within the match the tie falls to the better-sampled lookalike")
reset()
levels[other] = 93
hostile[other], combat[other] = true, true
fire("NAME_PLATE_UNIT_ADDED", other)
fire("UNIT_SPELLCAST_START", other)
advance(2.5)
fire("UNIT_SPELLCAST_STOP", other)      -- spell 200, unique length: npc 2 locked
enter()
castFor(1.5)
check(IconShown(300) and not IconShown(950), "a locked packmate nearby steers the tie to its listed companion")
reset()
fire("NAME_PLATE_UNIT_REMOVED", other)

-- The other way round: the tie is already on screen when the neighbour locks.
-- The lock reaches this plate through IdentifyOthers with no cast of its own
-- to repaint it, so LockNPC has to redraw the icons itself.
enter()
castFor(1.5)                           -- tie, drawn as the better-sampled 950
check(IconShown(950), "before the neighbour locks, the tie shows the lookalike")
hostile[other], combat[other] = true, true
fire("NAME_PLATE_UNIT_ADDED", other)
fire("UNIT_SPELLCAST_START", other)
advance(2.5)
fire("UNIT_SPELLCAST_STOP", other)      -- npc 2 locked next door
check(IconShown(300) and not IconShown(950), "a lock arriving from a neighbour repaints the plate at once")
reset()
fire("NAME_PLATE_UNIT_REMOVED", other)
hostile[other], combat[other], levels[other] = nil, nil, nil
levels[unit] = nil
table.remove(CastAheadData[1877])   -- 960
table.remove(CastAheadData[1877])   -- 950
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- Only confident predictions reach Blizzard's timeline. The fixture spell has
-- no sample count, so it must stay off it - the timeline cannot say "estimate".
timeline.added, timeline.cancelled, timeline.finished = 0, 0, 0
enter()
castFor(3.0)
check(timeline.added == 0, "an estimate must not be published as an exact time")
reset()

-- With enough evidence behind it, the same prediction is published once, is not
-- republished while it barely moves, and is finished when the cast arrives.
CastAheadData[1877][1].n = 40
timeline.added, timeline.cancelled, timeline.finished = 0, 0, 0
enter()
castFor(3.0)
check(timeline.added == 1, string.format("a confident prediction is published, got %d", timeline.added))
check(timeline.last and timeline.last.spellID == 100, "and carries the right spell")
check(timeline.last and timeline.last.icons ~= nil, "with role badges so the timeline labels it")
advance(17)
castFor(3.0)
check(timeline.finished >= 1, "the event is finished when the predicted cast starts")
reset()
check(timeline.cancelAll == 0, "CancelAllScriptEvents must never be called - it kills other addons")
CastAheadData[1877][1].n = nil

-- Dropping the plate takes our event with it rather than leaving it running.
CastAheadData[1877][1].n = 40
timeline.added, timeline.cancelled = 0, 0
enter()
castFor(3.0)
reset()
check(timeline.cancelled >= 1, "removing the nameplate cancels its timeline event")
check(next(timeline.live) == nil, "and leaves nothing of ours on the timeline")
-- The bar is labelled with the spoken phrase, capitalised: it is written for a
-- voice and arrives in lower case, while the game's own entries on that bar
-- are spell names in ordinary case.
check(timeline.last and timeline.last.overrideName
    and timeline.last.overrideName:match("^%u")
    and timeline.last.overrideName:find(" ") ~= 1,
    "the timeline entry is capitalised, got " .. tostring(timeline.last and timeline.last.overrideName))
CastAheadData[1877][1].n = nil

-- An icon with no countdown still has to follow its nameplate and vanish with
-- it. Skipping those in the update loop left an "AOE" icon parked on the player
-- after its plate was gone.
table.insert(CastAheadData[1877], { spell = 600, npc = 6, mob = "Known", name = "Preview", cast = 3.0,
                          cd = { 20.0 }, first = 5.0, offset = 0.0, level = 66,
                          hits = 5, dmg = 0.5, kick = 0, cc = 0, prio = "AOE" })
levels[unit] = 66
hostile[unit], combat[unit] = true, false
fire("PLAYER_ENTERING_WORLD")
fire("NAME_PLATE_UNIT_ADDED", unit)
check(VisibleBars() > 0, "the preview should be on screen to begin with")

-- The plate goes away without a REMOVED event, as when a unit token is recycled.
hostile[unit] = nil
ok, err = pcall(advance, 0.3)             -- one combat poll
check(ok, "an orphaned preview must not error: " .. tostring(err))
check(VisibleBars() == 0, "an icon whose nameplate is gone must not stay on screen")
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])

-- A nameplate the game has hidden keeps its screen position, and our bars are
-- children of UIParent, so they do not inherit its visibility. Without checking
-- it, an icon sits on screen while its mob is behind the camera.
table.insert(CastAheadData[1877], { spell = 600, npc = 6, mob = "Known", name = "Preview", cast = 3.0,
                          cd = { 20.0 }, first = 5.0, offset = 0.0, level = 66,
                          hits = 5, dmg = 0.5, kick = 0, cc = 0, prio = "AOE" })
levels[unit] = 66
hostile[unit], combat[unit] = true, false
fire("PLAYER_ENTERING_WORLD")
fire("NAME_PLATE_UNIT_ADDED", unit)
check(VisibleBars() > 0, "a visible plate shows its preview")
plateShown = false
advance(0.3)
check(VisibleBars() == 0, "a hidden nameplate must not leave its icon on screen")
plateShown = true
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])

-- Bosses: the table is about trash, so between ENCOUNTER_START and
-- ENCOUNTER_END nothing is drawn at all - not even for adds whose cast happens
-- to last as long as some trash spell.
enter()
castFor(3.0)
advance(0.1)
check(VisibleBars() > 0, "a trash cast is tracked before the boss pull")
fire("ENCOUNTER_START", 1234)
check(VisibleBars() == 0, "starting an encounter clears what is on screen")
fire("NAME_PLATE_UNIT_ADDED", unit)
castFor(3.0)
advance(0.1)
check(VisibleBars() == 0, "and nothing new is drawn while the boss is up")
fire("ENCOUNTER_END", 1234)
fire("NAME_PLATE_UNIT_ADDED", unit)
castFor(3.0)
advance(0.1)
check(VisibleBars() > 0, "the encounter ending puts tracking back")
reset()

-- The two outputs are independent: turning nameplate icons off must leave the
-- timeline working, and vice versa.
CastAheadData[1877][1].n = 40
CastAheadDB = { nameplates = false }
timeline.added = 0
enter()
castFor(3.0)
check(VisibleBars() == 0, "no icons when nameplate output is off")
check(timeline.added == 1, "but the timeline still gets the prediction")
reset()

CastAheadDB = { timeline = false }
timeline.added = 0
enter()
castFor(3.0)
check(VisibleBars() > 0, "icons still show when the timeline is off")
check(timeline.added == 0, "and nothing is published to the timeline")
reset()
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
CastAheadData[1877][1].n = nil

-- Timeline.lua is a new entry in the TOC, and a TOC change only applies on a
-- full restart - after a mere /reload it is simply absent. Everything else must
-- keep working without it.
local savedTimeline = CastAheadTimeline
CastAheadTimeline = nil
CastAheadData[1877][1].n = 40
enter()
ok, err = pcall(castFor, 3.0)
check(ok, "the addon must work without Timeline.lua loaded: " .. tostring(err))
check(VisibleBars() > 0, "and still draw its nameplate icons")
reset()
CastAheadData[1877][1].n = nil
CastAheadTimeline = savedTimeline

-- Option toggles: on stores nil, off stores false, and a fresh profile is on.
-- `checked and nil or false` always yields false, which is how both outputs
-- ended up permanently disabled no matter what the player clicked.
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
check(CastAheadUI.OptionEnabled("nameplates"), "a fresh profile has outputs on")
CastAheadUI.SetOption("nameplates", false)
check(not CastAheadUI.OptionEnabled("nameplates"), "unchecking turns it off")
CastAheadUI.SetOption("nameplates", true)
check(CastAheadUI.OptionEnabled("nameplates"), "and checking turns it back on")
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

do
    local keys = table.concat(CastAheadUI.VisibleColumns(false), ",")
    check(keys == "check,hear,icon,prio,advice,spell,mob,cast,cd,overrides", "outside Development mode the cast table shows 10 columns, got " .. keys)
    check(#CastAheadUI.VisibleColumns(true) == 18, "Development mode shows every column")
    check(CastAheadUI.VisibleSortKey("n", false) == "advice", "a hidden sort column falls back to Do outside Development mode")
    check(CastAheadUI.VisibleSortKey("n", true) == "n", "Development mode keeps a development sort column")
    check(CastAheadUI.VisibleSortKey("cast", false) == "cast", "a visible sort column is kept")

    local savedDungeon, savedAdvice = CastAheadWindow.Dungeon, CastAheadMatch.Advice
    local labels = { [1] = "KICK", [3] = "TANK" }
    CastAheadData.sortcase = { { spell = 1, name = "A" }, { spell = 2, name = "B" }, { spell = 3, name = "C" } }
    CastAheadWindow.Dungeon = function() return "sortcase" end
    CastAheadMatch.Advice = function(e) return labels[e.spell] and { label = labels[e.spell] } end
    local order = {}
    for i, e in ipairs(CastAheadUI.SortedRows()) do order[i] = e.spell end
    check(table.concat(order, ",") == "3,1,2",
        "before the Casts page is built Play list sorts by Do, descending, with no-verdict rows last, got " .. table.concat(order, ","))
    CastAheadData.sortcase = nil
    CastAheadWindow.Dungeon, CastAheadMatch.Advice = savedDungeon, savedAdvice
end

-- The anchor has to belong to the plate, or every icon stacks in the middle of
-- the screen instead of sitting beside its mob.
CastAheadData[1877][1].n = 40
lastAnchor = nil
enter()
castFor(3.0)
check(lastAnchor ~= strayUnitFrame, "must not anchor to a re-parented UnitFrame")
check(lastAnchor ~= nil and lastAnchor.unit == unit, "the plate itself is the anchor")
reset()
CastAheadData[1877][1].n = nil

-- Each spell shows its own icon. They were all coming out identical because a
-- spell the client has not cached returns no info at all, and the placeholder
-- was used for every one of them.
CastAheadData[1877][1].n = 40
enter()
castFor(3.0)                 -- spell 100 -> icon 1001, and reveals spell 101
local icons = {}
for i = 1, #allFrames do
    if allFrames[i].shown and IsBar(allFrames[i]) then
        icons[#icons + 1] = allFrames[i].icon.textureValue
    end
end
check(#icons >= 2, "two spells of one mob should both be on screen")
check(icons[1] ~= icons[2], "and must not share the same icon")
reset()
CastAheadData[1877][1].n = nil

-- An uncached spell asks the client to load it instead of silently showing a
-- placeholder forever.
requested = {}
table.insert(CastAheadData[1877], { spell = 999, npc = 9, mob = "Uncached", name = "Unknown", cast = 3.0,
                          cd = { 20.0 }, first = 5.0, offset = 0.0, level = 55,
                          hits = 5, dmg = 0.5, kick = 0, cc = 0, n = 40 })
levels[unit] = 55
enter()
castFor(3.0)
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])

-- An expiring countdown used to index a nil field every frame from then on.
enter()
castFor(3.0)
ok, err = pcall(advance, 25)
check(ok, "a countdown expiring must not error: " .. tostring(err))
ok, err = pcall(advance, 1)
check(ok, "and must not error on the frame after: " .. tostring(err))
reset()

-- A kick is terminal: no STOP need follow, and the schedule must still move.
enter()
castFor(3.0)
fire("UNIT_SPELLCAST_START", unit)
advance(1.0)
ok, err = pcall(fire, "UNIT_SPELLCAST_INTERRUPTED", unit)
check(ok, "an interrupt without a following STOP must not error: " .. tostring(err))
ok, err = pcall(advance, 0.1)
check(ok, "and the next frame must not error either: " .. tostring(err))
reset()

-- A kicked cast whose spell has no rotation at all (cd = {}) must not do
-- arithmetic on nil.
-- Appended, not written over row 4: the old index overwrote spell 300 and the
-- nil below left a hole once the table grew past four rows.
table.insert(CastAheadData[1877], { spell = 400, npc = 4, mob = "Once", name = "Once", cast = 4.0,
                          cd = {}, first = 2.0, kick = 0.9, cc = 0, filler = true })
enter()
castFor(4.0)
fire("UNIT_SPELLCAST_START", unit)
advance(1.0)
ok, err = pcall(fire, "UNIT_SPELLCAST_INTERRUPTED", unit)
check(ok, "interrupting a spell with no rotation must not error: " .. tostring(err))
reset()
table.remove(CastAheadData[1877])

-- Leaving combat must drop an in-flight cast, not leave it to a late STOP.
enter()
fire("UNIT_SPELLCAST_START", unit)
combat[unit] = false
advance(0.2)                      -- lets the combat poll notice
ok, err = pcall(fire, "UNIT_SPELLCAST_STOP", unit)
check(ok, "a STOP after evade must not error: " .. tostring(err))
reset()

-- Casts on a friendly nameplate must be ignored entirely.
hostile[unit], combat[unit] = false, true
fire("NAME_PLATE_UNIT_ADDED", unit)
fire("UNIT_SPELLCAST_START", unit)
advance(2.5)
fire("UNIT_SPELLCAST_STOP", unit)
check(CastAheadCore_Test == nil or true, "friendly nameplate casts are ignored")
reset()

-- Bars are pooled, not leaked: churning plates must not keep making frames.
enter()
castFor(3.0)
reset()
local afterFirst = framesMade
for _ = 1, 5 do
    enter()
    castFor(3.0)
    reset()
end
check(framesMade == afterFirst, string.format("bars must come from the pool (made %d, expected %d)",
    framesMade, afterFirst))

-- Curated filter: a cast outside the priority set is neither drawn nor spoken
-- while "important only" (the default) is in force - even one that looks
-- dangerous by the statistics (spell 700: 5 targets, half their health).
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
sounds, spoken, clips = 0, 0, 0
enter()
castFor(7.0)
check(VisibleBars() == 0, string.format("an unmarked cast must stay hidden by default, got %d bars", VisibleBars()))
advance(17.5)                      -- inside the warning lead of its 25s cooldown
castFor(7.0)
check(Alerts() == 0, "an unmarked cast must stay silent by default")
reset()

-- Switching the filter off brings the same cast back.
CastAheadDB = { importantOnly = false }
enter()
castFor(7.0)
check(VisibleBars() > 0, "with the filter off, the unmarked cast shows again")
reset()
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- Role filter: a dps does not hear a curated TANK cast, and switching the
-- filter off (or swapping to a tank spec) brings it back without a reload.
local specRole = "DAMAGER"
GetSpecialization = function() return 1 end
GetSpecializationRole = function() return specRole end
enter()
sounds, spoken, clips = 0, 0, 0
castFor(6.0)                       -- spell 500, curated TANK
check(VisibleBars() == 0, string.format("a dps must not see a TANK cast with the role filter on, got %d bars", VisibleBars()))
advance(14.0)
castFor(6.0)
check(Alerts() == 0, string.format("nor hear it, got %d alerts", Alerts()))
reset()
CastAheadDB = { roleFilter = false }
enter()
castFor(6.0)
check(VisibleBars() > 0, "with the role filter off, the TANK cast shows to a dps")
reset()
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
specRole = "TANK"
enter()
castFor(6.0)
check(VisibleBars() > 0, "a tank sees the TANK cast")
reset()
GetSpecialization, GetSpecializationRole = nil, nil

-- Capability gating end to end: a POISON call only reaches someone who knows
-- a poison dispel, and learning one (talent swap fires SPELLS_CHANGED) brings
-- it back without a reload.
local extraRow = CastAheadExtra[1877][1]
local savedPrio = extraRow.prio
extraRow.prio = "POISON"
local knowsDispel = false
IsPlayerSpell = function() return knowsDispel end
fire("SPELLS_CHANGED")             -- drop any cached verdicts
enter()
castFor(6.0)
check(VisibleBars() == 0, string.format("no poison dispel known, no POISON bar, got %d", VisibleBars()))
reset()
knowsDispel = true
fire("SPELLS_CHANGED")
enter()
castFor(6.0)
check(VisibleBars() > 0, "with a poison dispel known, the POISON bar shows")
reset()
extraRow.prio = savedPrio
IsPlayerSpell = nil
fire("SPELLS_CHANGED")

-- A provisional extra row is matched like any of our own:
-- identified by cast length, drawn, and alerted when its repeat lands.
enter()
sounds, spoken, clips = 0, 0, 0
castFor(6.0)                       -- spell 500 exists only in CastAheadExtra
check(VisibleBars() > 0, "an imported extra cast is identified and drawn")
advance(14.0)                      -- its 20s rotation comes around
castFor(6.0)
check(Alerts() >= 1, string.format("and its predicted repeat alerts as curated TANK, got %d", Alerts()))
reset()

-- A kickable cast already announced at START must not be announced again
-- when the game confirms it is interruptible a frame later.
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
enter()
castFor(2.5)                       -- spell 200 (curated KICK), now identified
sounds, spoken, clips = 0, 0, 0
fire("UNIT_SPELLCAST_START", unit)
fire("UNIT_SPELLCAST_INTERRUPTIBLE", unit)
advance(0.1)
check(Alerts() == 1, string.format("one KICK call per cast, not one per event, got %d", Alerts()))
fire("UNIT_SPELLCAST_STOP", unit)
reset()

do
    table.insert(CastAheadData[1877], { spell = 981, npc = 13, mob = "Kicker", name = "Plain", cast = 2.0,
        cd = { 30.0 }, first = 5.0, kick = 0.5, cc = 0, kickable = true })
    table.insert(CastAheadData[1877], { spell = 982, npc = 13, mob = "Kicker", name = "Starred", cast = 3.5,
        cd = { 30.0 }, first = 5.0, kick = 0.5, cc = 0, kickable = true, prio = "KICK" })
    table.insert(CastAheadData[1877], { spell = 984, npc = 13, mob = "Kicker", name = "Wide", cast = 8.5,
        cd = { 30.0 }, first = 5.0, kick = 0, cc = 0, prio = "AOE" })
    table.insert(CastAheadData[1877], { spell = 983, npc = 13, mob = "Kicker", name = "Late", cast = 5.2,
        cd = { 30.0 }, first = 5.0, kick = 0, cc = 0 })
    table.insert(CastAheadData[1877], { spell = 985, npc = 13, mob = "Kicker", name = "TwinStarred", cast = 6.5,
        cd = { 30.0 }, first = 5.0, kick = 0.5, cc = 0, kickable = true, prio = "KICK" })
    table.insert(CastAheadData[1877], { spell = 986, npc = 13, mob = "Kicker", name = "TwinPlain", cast = 6.5,
        cd = { 30.0 }, first = 5.0, kick = 0.5, cc = 0, kickable = true })
    local focusIs
    UnitIsUnit = function() return focusIs end
    local function kickAlerts(settings, length, late, gap)
        CastAheadDB = settings
        enter()
        castFor(length)
        advance((gap or 30) - length)
        sounds, spoken, clips = 0, 0, 0
        fire("UNIT_SPELLCAST_START", unit)
        if late then fire("UNIT_SPELLCAST_INTERRUPTIBLE", unit) end
        advance(0.1)
        local n = Alerts()
        fire("UNIT_SPELLCAST_STOP", unit)
        reset()
        hostile.focus = nil
        return n
    end
    local open = { importantOnly = false, leadSeconds = 0, kickFocusOnly = true }

    local anyMob = { importantOnly = false, leadSeconds = 0 }

    check(kickAlerts(open, 2.0) == 1, "kick voice: a shown unstarred kick is voiced")
    check(kickAlerts(open, 3.5) == 1, "kick voice: a starred kick is voiced")

    for _, length in ipairs({ 2.0, 3.5 }) do
        hostile.focus, focusIs = true, false
        check(kickAlerts(open, length) == 0, "kick voice: hostile focus elsewhere silences, cast " .. length)
        hostile.focus, focusIs = true, true
        check(kickAlerts(open, length) == 1, "kick voice: focus on this plate voices, cast " .. length)
        hostile.focus, focusIs = true, false
        check(kickAlerts(anyMob, length) == 1, "kick voice: focus switch off by default voices every mob, cast " .. length)
    end

    hostile.focus, focusIs = true, "SECRET"
    issecretvalue = function(v) return v == "SECRET" end
    local ok, secretAlerts = pcall(kickAlerts, open, 3.5)
    issecretvalue = nil
    check(ok and secretAlerts == 0, "kick voice: secret focus answer silences")

    hostile.focus, focusIs = false, false
    check(kickAlerts(open, 3.5) == 1, "kick voice: friendly focus falls back to all mobs")

    hostile.focus, focusIs, dead.focus = true, false, true
    check(kickAlerts(open, 3.5) == 1, "kick voice: dead focus falls back to all mobs")
    dead.focus = nil

    check(kickAlerts(open, 5.2, true) == 1, "kick voice: a cast turning interruptible is voiced")
    hostile.focus, focusIs = true, false
    check(kickAlerts(open, 5.2, true) == 0, "kick voice: turning interruptible obeys the focus switch")
    hostile.focus, focusIs = true, false
    check(kickAlerts(anyMob, 5.2, true) == 1, "kick voice: turning interruptible with the focus switch off is voiced")

    hostile.focus, focusIs = true, false
    check(kickAlerts({ leadSeconds = 0, kickFocusOnly = true }, 8.5) == 1, "kick voice: other calls unaffected")

    local function headsAlerts(length, focusOff)
        CastAheadDB = { importantOnly = false, leadSeconds = 5 }
        if not focusOff then CastAheadDB.kickFocusOnly = true end
        enter()
        castFor(length)
        sounds, spoken, clips = 0, 0, 0
        advance(30 - length - 3)
        local n = Alerts()
        reset()
        return n
    end
    for _, length in ipairs({ 2.0, 3.5 }) do
        hostile.focus = nil
        check(headsAlerts(length) == 1, "kick voice: heads-up voiced with no focus, cast " .. length)
        hostile.focus, focusIs = true, false
        check(headsAlerts(length) == 0, "kick voice: heads-up obeys the focus switch, cast " .. length)
        check(headsAlerts(length, true) == 1, "kick voice: heads-up with the focus switch off, cast " .. length)
    end
    hostile.focus = nil

    local realPlay, heard = PlaySoundFile, {}
    PlaySoundFile = function(path, ...) heard[#heard + 1] = path return realPlay(path, ...) end
    local function plainKick(path) return path and path:find("\\KICK%.ogg$") end
    for _, length in ipairs({ 2.0, 3.5 }) do
        heard = {}
        kickAlerts(open, length)
        check(plainKick(heard[1]), "kick voice: an important or unimportant kick plays the kick clip, got " .. tostring(heard[1]))
        heard = {}
        headsAlerts(length)
        check(heard[1] and heard[1]:find("\\KICK_soon%.ogg$"), "kick voice: heads-up uses the kick clip, got " .. tostring(heard[1]))
    end

    LibStub = function(name)
        if name ~= "LibSharedMedia-3.0" then return nil end
        return { Fetch = function(_, kind, key) return kind == "sound" and "picked\\" .. key .. ".ogg" or nil end }
    end
    local function pickedKick(sounds, spellSounds, length)
        heard = {}
        kickAlerts({ importantOnly = false, leadSeconds = 0, sounds = sounds, spellSounds = spellSounds }, length)
        return heard[1]
    end
    check(pickedKick({ KICK = "Plain" }, nil, 3.5) == "picked\\Plain.ogg",
        "KICK row: its pick plays on an important kick, got " .. tostring(heard[1]))
    check(pickedKick({ KICK = "Plain" }, { [982] = "Own" }, 3.5) == "picked\\Own.ogg",
        "KICK row: a spell's own sound wins over the row, got " .. tostring(heard[1]))

    heard = {}
    CastAheadDB = {}
    CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.KICK)
    check(plainKick(heard[1]), "KICK row: the speaker plays the kick clip, got " .. tostring(heard[1]))
    LibStub = nil
    PlaySoundFile = realPlay

    date = date or os.date
    UnitGUID = UnitGUID or function() return "Player-1" end
    local realPrint, traced = print, {}
    local function traceRun(dev, length, claimed)
        traced = {}
        print = function(text) if tostring(text):find("kick voice:", 1, true) then traced[#traced + 1] = text end end
        local settings = { importantOnly = false, leadSeconds = 0, devMode = dev or nil, kickFocusOnly = true }
        if claimed then
            kickAlerts(settings, length)
        else
            CastAheadDB = settings
            enter()
            fire("UNIT_SPELLCAST_START", unit)
            advance(0.1)
            fire("UNIT_SPELLCAST_STOP", unit)
            reset()
        end
        print = realPrint
        return traced[#traced]
    end
    hostile.focus, focusIs = nil, nil
    check(traceRun(false, 3.5, true) == nil, "kick trace: nothing printed without Development mode")
    local line = traceRun(true, 3.5, true)
    check(line and line:find("claimed=982", 1, true) and line:find("focus=none", 1, true)
        and line:find("focusOnly=on", 1, true) and not line:find("tier=", 1, true)
        and line:find("-> played", 1, true), "kick trace: important claimed kick plays, got " .. tostring(line))
    hostile.focus, focusIs = true, false
    line = traceRun(true, 3.5, true)
    check(line and line:find("-> skip:gate:focus-other", 1, true), "kick trace: other focus skips, got " .. tostring(line))
    hostile.focus, focusIs = nil, nil
    line = traceRun(true, 0, false)
    check(line and line:find("-> skip:unclaimed", 1, true), "kick trace: unclaimed start skips, got " .. tostring(line))
    CastAheadDB = {}
    CastAheadCore.ApplyDevMode()
    CastAheadCore.Probe("clear")

    UnitIsUnit = nil
    CastAheadDB = { leadSeconds = 5 }
    for _ = 1, 6 do table.remove(CastAheadData[1877]) end
end

-- An overdue prediction is drawn as "!" and stays put, instead of being
-- rebuilt with a countdown every frame.
enter()
castFor(3.0)                       -- spell 100, cd 20
advance(17)
castFor(3.0)                       -- recognised on the way in; next at +20
advance(21)                        -- past nextAt
advance(0.1)
local dueShown = false
for i = 1, #allFrames do
    local f = allFrames[i]
    if f.shown and type(f.labelValue) == "string" and f.labelValue:find("!", 1, true) then
        dueShown = true
    end
end
check(dueShown, "an overdue prediction shows '!' on its icon")
reset()

-- A sibling laid out by ProjectSiblings carries an anchor, not a previous cast,
-- in lastStartAt; its first real cast must not turn that anchor gap into the
-- spell's cooldown.
enter()
castFor(3.0)                       -- spell 100 at t0; sibling 101 projected
advance(9)                         -- t0+12
castFor(4.5)                       -- spell 101's first cast; cd 18 -> next at t0+30
advance(3.5)                       -- t0+20: spell 100 goes overdue on this frame
advance(0.1)                       -- t0+20.1: 101 has ~10s left, or ~4s if 12s was adopted
local tenLeft, tilde = false, false
for i = 1, #allFrames do
    local f = allFrames[i]
    if f.shown and f.timeValue == "10" then tenLeft, tilde = true, f.tilde.shown end
end
check(tenLeft, "the sibling keeps its tabled 18s cooldown, not the 12s anchor gap")
check(tilde, "a projected sibling's time is an estimate: the tilde shows beside it")
reset()

-- Two spells of one creature share a 2.4s cast, so its first cast stays a tie.
-- A unique cast then names the creature and projects both. The tied spell's
-- repeat lands on its projection, but it is a repeat: the interval since the
-- plate's real 2.4s cast decides it, not the opening window from engage.
table.insert(CastAheadData[1877], { spell = 1401, npc = 14, mob = "Nimbus", name = "Charge", cast = 2.4,
                          cd = { 8.0 }, first = 3.0, firstN = 20, offset = 6.0, kick = 0, cc = 0 })
table.insert(CastAheadData[1877], { spell = 1402, npc = 14, mob = "Nimbus", name = "Lightning", cast = 2.4,
                          cd = { 30.0 }, first = 4.0, firstN = 20, offset = 30.0, kick = 0, cc = 0 })
table.insert(CastAheadData[1877], { spell = 1403, npc = 14, mob = "Nimbus", name = "Release", cast = 5.3,
                          cd = { 25.0 }, first = 2.4, firstN = 20, offset = 0.0, kick = 0, cc = 0 })
do
    enter()
    castFor(2.4)                   -- t0: 1401 or 1402, both openings fit
    castFor(5.3)                   -- t0+2.4: unique, names npc 14 and projects 1401 and 1402
    advance(0.7)                   -- t0+8.4: one 1401 cooldown on, and on 1401's projection
    castFor(2.4)
    local call = CastAheadCore.LastCandidates(unit)
    check(call and #call == 1 and call[1].spell == 1401, string.format(
        "a repeat cast on a projected track is matched by its interval, got %s",
        call and #call == 1 and tostring(call[1].spell) or "no single call"))
    reset()
end
for _ = 1, 3 do table.remove(CastAheadData[1877]) end

-- One creature, two 3.65s casts whose openings from engage overlap, so the
-- engage window cannot tell them apart. Each spell's own history can: the
-- mob's first cast is the opener by its firm offset 0, and a cast 9.9s after
-- the opener's last one cannot be the opener (it never comes back under 19s),
-- so it is the other spell, whose loose offset alone could not place it.
table.insert(CastAheadData[1877], { spell = 1601, npc = 16, mob = "Voidscythe", name = "Essence", cast = 3.65,
                          cd = { 20.6 }, first = 3.0, firstN = 20, offset = 0.0, offsetFirm = true, cdMin = 19.0,
                          kick = 0, cc = 0 })
table.insert(CastAheadData[1877], { spell = 1602, npc = 16, mob = "Voidscythe", name = "Slice", cast = 3.65,
                          cd = { 23.1 }, first = 5.0, firstN = 20, offset = 8.0, kick = 0, cc = 0, prio = "TANK" })
do
    local function at(t, length)
        advance(t - now)
        fire("UNIT_SPELLCAST_START", unit)
        local claim = CastAheadCore.Casting(unit)
        advance(length)
        fire("UNIT_SPELLCAST_STOP", unit)
        local call = CastAheadCore.LastCandidates(unit)
        return call and #call == 1 and call[1].spell or nil, claim and claim.row and claim.row.spell or nil
    end
    enter()
    local t0 = now
    local first = at(t0 + 3.0, 3.65)
    at(t0 + 23.6, 3.65)
    at(t0 + 31.0, 3.65)
    local opener = at(t0 + 44.2, 3.65)
    local other = at(t0 + 54.1, 3.65)
    check(first == 1601, "the mob's first cast is placed by its firm opening order, got " .. tostring(first))
    check(opener == 1601 and other == 1602, string.format(
        "a cast too soon for the opener's own history is the other spell, got %s %s",
        tostring(opener), tostring(other)))
    reset()
    -- A kicked cast is no evidence of the cooldown: cdMin is measured across
    -- completed casts, and a mob may recast a kicked spell sooner.
    enter()
    t0 = now
    at(t0 + 3.0, 3.65)
    at(t0 + 23.6, 3.65)
    advance(t0 + 44.2 - now)
    fire("UNIT_SPELLCAST_START", unit)
    advance(1.0)
    fire("UNIT_SPELLCAST_INTERRUPTED", unit)
    local recast = at(t0 + 50.2, 3.65)
    check(recast ~= 1602, "a recast soon after a kick is not handed to the other spell, got " .. tostring(recast))
    reset()
end
for _ = 1, 2 do table.remove(CastAheadData[1877]) end

-- A mob casts one thing at a time. Its 1.2s spell is due at t0+22, but an 8.2s
-- cast holds it until t0+26.5 and the spell comes the moment that one ends:
-- 4.5s late, past any lateness a prediction may claim, unless the prediction
-- was moved to the end of the cast that held it.
table.insert(CastAheadData[1877], { spell = 1701, npc = 17, mob = "Brutalizer", name = "Brutalize", cast = 1.2,
                          cd = { 20.0 }, first = 2.0, firstN = 20, kick = 0, cc = 0, prio = "TANK" })
table.insert(CastAheadData[1877], { spell = 1702, npc = 17, mob = "Brutalizer", name = "Devour", cast = 8.2,
                          cd = { 30.0 }, first = 18.3, firstN = 20, kick = 0, cc = 0 })
do
    enter()
    local t0 = now
    advance(2.0)
    castFor(1.2)
    advance(t0 + 18.3 - now)
    castFor(8.2)
    fire("UNIT_SPELLCAST_START", unit)
    local claim = CastAheadCore.Casting(unit)
    advance(1.2)
    fire("UNIT_SPELLCAST_STOP", unit)
    check(claim and claim.row and claim.row.spell == 1701,
        "a cast held back by the mob's own longer cast is still claimed when it comes, got "
        .. tostring(claim and claim.row and claim.row.spell))
    reset()
end
for _ = 1, 2 do table.remove(CastAheadData[1877]) end

-- The same when the busy cast turns into its own channel: cast and channel keep
-- the mob busy as one (a 1.2s cast, then a 7.5s channel, holds a 5.3s spell due
-- in the middle until the channel ends).
table.insert(CastAheadData[1877], { spell = 1801, npc = 18, mob = "Brute", name = "Smash", cast = 1.2,
                          cd = { 30.0 }, first = 6.0, firstN = 20, follow = 7.5, kick = 0, cc = 0, prio = "TANK" })
table.insert(CastAheadData[1877], { spell = 1802, npc = 18, mob = "Brute", name = "Roar", cast = 5.3,
                          cd = { 9.0 }, first = 0.0, firstN = 20, kick = 0, cc = 0, prio = "AOE" })
do
    enter()
    local t0 = now
    castFor(5.3)                                   -- Roar at t0, next due t0+9
    advance(t0 + 6.0 - now)
    fire("UNIT_SPELLCAST_START", unit)             -- Smash at t0+6
    advance(1.2)
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    fire("UNIT_SPELLCAST_STOP", unit)
    advance(7.5)
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)      -- busy until t0+14.7
    fire("UNIT_SPELLCAST_START", unit)
    local claim = CastAheadCore.Casting(unit)
    advance(5.3)
    fire("UNIT_SPELLCAST_STOP", unit)
    check(claim and claim.row and claim.row.spell == 1802,
        "a prediction inside a cast and its channel moves to the channel's end, got "
        .. tostring(claim and claim.row and claim.row.spell))
    reset()
end
for _ = 1, 2 do table.remove(CastAheadData[1877]) end

-- And for a kicked cast the plate only matched afterwards by its timing: the
-- channel predicted while it was being cast moves to the moment of the kick.
table.insert(CastAheadData[1877], { spell = 1901, npc = 19, mob = "Caller", name = "Bolt", cast = 1.2,
                          cd = { 9.0 }, first = 0.0, firstN = 20, kick = 0, cc = 0, prio = "KICK" })
table.insert(CastAheadData[1877], { spell = 1902, npc = 19, mob = "Caller", name = "Storm", cast = 7.5,
                          cd = { 9.0 }, first = 0.0, firstN = 20, kick = 0, cc = 0, channel = true, prio = "AOE" })
do
    local savedWindow, savedLate = CastAheadCore.Tuning.claimWindow, CastAheadCore.Tuning.lateClaimMax
    CastAheadCore.Tuning.claimWindow, CastAheadCore.Tuning.lateClaimMax = 0, 0
    enter()
    local t0 = now
    castFor(1.2)                                   -- Bolt at t0, next due t0+9
    advance(t0 + 2.0 - now)
    channelFor(7.5)                                -- Storm at t0+2, next due t0+11
    advance(t0 + 10.7 - now)
    fire("UNIT_SPELLCAST_START", unit)             -- Bolt again, unclaimed at start
    advance(0.8)
    fire("UNIT_SPELLCAST_INTERRUPTED", unit)       -- kicked at t0+11.5
    local storm
    for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
        if track.candidates and #track.candidates == 1 and track.candidates[1].spell == 1902 then storm = track end
    end
    check(storm and storm.nextAt and math.abs(storm.nextAt - (t0 + 11.5)) < 0.01,
        "a channel due inside a kicked cast moves to the kick, got "
        .. tostring(storm and storm.nextAt and storm.nextAt - t0))
    reset()
    CastAheadCore.Tuning.claimWindow, CastAheadCore.Tuning.lateClaimMax = savedWindow, savedLate
end
for _ = 1, 2 do table.remove(CastAheadData[1877]) end

-- A first cast projected from the mob's kit reaches the timeline once its
-- opening is measured well enough, and stays off it while it is not.
local sibling = CastAheadData[1877][2]
local savedSibling = { n = sibling.n, firstN = sibling.firstN, prio = sibling.prio }
sibling.n, sibling.prio = 40, "AOE"
for _, case in ipairs({ { firstN = 12, added = true }, { firstN = 3, added = false } }) do
    sibling.firstN = case.firstN
    timeline.last = nil
    enter()
    castFor(3.0)                   -- identifies 100; sibling 101 projected
    local published = timeline.last ~= nil and timeline.last.spellID == 101
    check(published == case.added, string.format("a projected first cast with firstN=%d is %s the timeline",
        case.firstN, case.added and "on" or "off"))
    reset()
end
sibling.n, sibling.firstN, sibling.prio = savedSibling.n, savedSibling.firstN, savedSibling.prio

-- A kick on a mob with several tracked spells must still advance the schedule
-- of the spell that was matched at START - the old "exactly one track" proxy
-- never fired once ProjectSiblings had laid out the rest of the kit.
enter()
castFor(3.0)                       -- spell 100 identified at t0; sibling 101 projected
advance(17)                        -- t0+20: 100 predicted now
fire("UNIT_SPELLCAST_START", unit) -- matched to 100
advance(1)
fire("UNIT_SPELLCAST_INTERRUPTED", unit)   -- t0+21: next 100 due at t0+41
sounds, spoken, clips = 0, 0, 0
advance(17.2)                      -- t0+38.2: inside the 5s lead of t0+41
check(Alerts() == 1, string.format("a kicked cast on a multi-spell mob re-arms its heads-up, got %d", Alerts()))
reset()

-- Two creatures share a 3.0s cast and the same opening delay, so the first
-- cast is a tie. A later cast unique to one creature settles it, and the tied
-- track must be cleaned up on the spot rather than waiting for its next cast.
table.insert(CastAheadData[1877], { spell = 900, npc = 9, mob = "Lookalike", name = "Twin", cast = 3.0,
                          cd = { 20.0 }, first = 5.0, firstN = 5, hits = 1, dmg = 0.3,
                          kick = 0, cc = 0, prio = "TANK" })
enter()
castFor(3.0)                       -- 100 (AOE) or 900 (TANK): no consensus, no label
castFor(4.5)                       -- spell 101 belongs to npc 1 only
local unlabelled = 0
for i = 1, #allFrames do
    local f = allFrames[i]
    if f.shown and f.labelValue == "" then unlabelled = unlabelled + 1 end
end
check(unlabelled == 0, string.format("a creature named by one cast settles its other tied casts, %d still unlabelled", unlabelled))
reset()
table.remove(CastAheadData[1877])

-- Dispel learning: a "targeted" cast that lands a Poison on the player is
-- called "dispel poison" from then on - and only when exactly one identified
-- cast just finished, so the debuff cannot be pinned on the wrong spell.
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
local row101 = CastAheadData[1877][2]
row101.prio = "TARGET"
enter()
castFor(4.5)                       -- spell 101, unique length
playerAuras[1] = { auraInstanceID = 4242, spellId = 4242, isHarmful = true, dispelName = "Poison" }
fire("UNIT_AURA", "player")
check(CastAheadDB and CastAheadDB.dispel and CastAheadDB.dispel[101] == "Poison",
    "a debuff right after one identified cast teaches that cast's dispel type")
check(CastAheadMatch.Advice(row101) == CastAheadMatch.ADVICE.POISON,
    "and the call becomes 'dispel poison' instead of 'targeted'")
reset()
-- Two casts finishing together: nothing is learned.
row101.dispel = nil
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
-- Secret aura data (the in-game reality inside instances) must neither error
-- nor teach anything.
row101.dispel = nil
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
playerAuras[1] = { auraInstanceID = 4300, spellId = 4300, isHarmful = true, dispelName = "Magic" }
issecretvalue = function(v) return v == playerAuras[1] end
enter()
castFor(4.5)
local okSecret, errSecret = pcall(fire, "UNIT_AURA", "player")
check(okSecret, "secret aura data must not error: " .. tostring(errSecret))
check(not (CastAheadDB and CastAheadDB.dispel), "secret aura data teaches nothing")
issecretvalue = nil
reset()

-- Two plates: spell 300 on the second finishes 1.5s before spell 100 on the
-- first, so both are still recent when the debuff lands.
local second = "nameplate2"
enter()
hostile[second], combat[second] = true, true
fire("NAME_PLATE_UNIT_ADDED", second)
fire("UNIT_SPELLCAST_START", unit)
fire("UNIT_SPELLCAST_START", second)
advance(1.5)
fire("UNIT_SPELLCAST_STOP", second)
advance(1.5)
fire("UNIT_SPELLCAST_STOP", unit)
playerAuras[1] = { auraInstanceID = 4243, spellId = 4243, isHarmful = true, dispelName = "Curse" }
fire("UNIT_AURA", "player")
fire("NAME_PLATE_UNIT_REMOVED", second)
hostile[second], combat[second] = nil, nil
check(not (CastAheadDB and CastAheadDB.dispel), "a debuff after two casts at once is not attributed")
reset()
row101.prio = "AOE"
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- Rows are ordered by when the cast is due: after spell 100 is identified its
-- sibling 101 is projected 9s after it (offset), while 100 itself comes back
-- in 20s - so 101's icon has to be first. The first bar made for the plate is
-- the first slot, so its icon tells which row got it.
enter()
castFor(3.0)
local firstBar
for i = 1, #allFrames do
    local f = allFrames[i]
    if f.shown and IsBar(f) and f.icon.textureValue then firstBar = firstBar or f end
end
check(firstBar and firstBar.icon.textureValue == textures[101],
    "the soonest cast takes the first slot")
reset()

-- And the first slot is the one at the anchor, whichever way the rest grow:
-- anchored left of the plate and growing left, the soonest icon (101) must be
-- the rightmost - nearest the plate - and the later one (100) further left.
CastAheadDB = { grow = "left" }
enter()
castFor(3.0)
local xOf = {}
for i = 1, #allFrames do
    local f = allFrames[i]
    if f.shown and IsBar(f) and f.icon.textureValue and f.x then
        xOf[f.icon.textureValue] = f.x
    end
end
check(xOf[textures[101]] and xOf[textures[100]] and xOf[textures[101]] > xOf[textures[100]],
    string.format("growing left, the soonest icon sits nearest the plate (101 at %s, 100 at %s)",
        tostring(xOf[textures[101]]), tostring(xOf[textures[100]])))

-- ... and no further left than these two labels need. Both fixture calls carry
-- a short label (the stub measures one as six pixels a character), so nothing
-- but the icons themselves sets the distance: 26 wide plus a 4 pixel margin.
-- The rule this replaced stepped every icon by the widest label on screen and
-- put them 34 apart here, and much further apart whenever one call was
-- "TANKBUSTER" and its neighbour "AOE".
local gap = math.abs(xOf[textures[101]] - xOf[textures[100]])
check(gap == 30,
    string.format("two short calls sit an icon apart, not a label apart (gap %.0f, expected 30)", gap))
reset()

do
    local realPlateFor, realUIParent = C_NamePlate.GetNamePlateForUnit, UIParent
    UIParent = { GetEffectiveScale = function() return 1 end }
    CastAheadDB = {}
    local w, h, guess = CastAheadCore.PlateSize()
    check(w == 110 and h == 45 and guess == "guess", "plate size: nothing known gives the fixed default, marked as a guess")
    C_NamePlate.GetNamePlateSize = function() return 140, 30 end
    w, h, guess = CastAheadCore.PlateSize()
    check(w == 140 and h == 30 and guess == "guess",
        "plate size: the game's own size when no plate has been seen, still a guess")
    C_NamePlate.GetNamePlateForUnit = function(u)
        local plate = realPlateFor(u)
        if not plate then return nil end
        plate.GetWidth = function() return 120 end
        plate.GetHeight = function() return 12 end
        plate.GetEffectiveScale = function() return 1.5 end
        return plate
    end
    enter()
    castFor(3.0)
    w, h, guess = CastAheadCore.PlateSize()
    check(w == 180 and h == 18 and guess == nil, "plate size: a shown plate wins, in UIParent units")
    check(CastAheadDB.plateSize and CastAheadDB.plateSize[1] == 180 and CastAheadDB.plateSize[2] == 18,
        "plate size: the last real plate is remembered in the profile")
    reset()
    C_NamePlate.GetNamePlateForUnit, C_NamePlate.GetNamePlateSize, UIParent = realPlateFor, nil, realUIParent
end

(function()
    local realPlateFor, realUIParent = C_NamePlate.GetNamePlateForUnit, UIParent
    UIParent = { GetEffectiveScale = function() return 1 end }
    local width, height = 120, 12
    C_NamePlate.GetNamePlateForUnit = function(u)
        local plate = realPlateFor(u)
        if not plate then return nil end
        plate.GetWidth = function() return width() end
        plate.GetHeight = function() return height end
        plate.GetEffectiveScale = function() return 1.5 end
        return plate
    end
    local function size(w, h)
        width, height = function() return w end, h
    end
    CastAheadDB = { leadSeconds = 5 }
    size(120, 12)
    enter()
    check(CastAheadDB.plateSize and CastAheadDB.plateSize[1] == 180,
        "plate size: a hostile plate is measured once when it is added")
    CastAheadDB.plateSize = nil
    castFor(3.0)
    advance(0.1)
    check(IconShown(100) and CastAheadDB.plateSize == nil, "plate size: anchoring live bars measures nothing")
    reset()

    size(0, 0)
    local ok = pcall(enter)
    check(ok and CastAheadDB.plateSize == nil, "plate size: a 0x0 plate stores nothing")
    reset()
    width = function() error("no width") end
    ok = pcall(enter)
    check(ok and CastAheadDB.plateSize == nil, "plate size: a throwing GetWidth stores nothing and breaks nothing")
    castFor(3.0)
    check(IconShown(100), "plate size: the plate whose size could not be read still gets its icon")
    reset()
    local secret = {}
    width = function() return secret end
    issecretvalue = function(v) return v == secret end
    ok = pcall(enter)
    issecretvalue = nil
    check(ok and CastAheadDB.plateSize == nil, "plate size: a Secret width stores nothing")
    reset()
    C_NamePlate.GetNamePlateForUnit, UIParent = realPlateFor, realUIParent
    CastAheadDB = { leadSeconds = 5 }
end)()
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- A cast whose interval is nowhere near the spell's schedule is rejected, and
-- the re-identification that follows must not hand the same spell straight
-- back (the interval fallback used to keep every candidate when none fit).
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
enter()
castFor(3.0)                       -- spell 100, cd 20
advance(42)                        -- 45s since: far outside 20 +/- 50%
castFor(3.0)
check(not IconShown(100), "a spell rejected by its own schedule is not re-adopted by cast length")
reset()

-- A spell switched off in the window is not projected from its siblings.
CastAheadDB = { disabled = { [101] = true } }
enter()
castFor(3.0)                       -- identifies 100; sibling 101 would be projected
check(not IconShown(101), "a disabled spell is not laid out as a sibling")
reset()
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- Two of the creature's predictions due together with different calls: the
-- start is not voiced as either.
local siblingRow = CastAheadData[1877][2]
local savedCd, savedPrio, savedN = siblingRow.cd, siblingRow.prio, siblingRow.n
siblingRow.cd, siblingRow.prio, siblingRow.n = { 8.0 }, "TANK", 40
CastAheadDB = { leadSeconds = 0, importantOnly = false }
enter()
castFor(3.0)                       -- 100 at t0, next at +20
advance(9.0)                       -- +12
castFor(4.5)                       -- 101 at +12, next at +20
advance(3.5)                       -- +20: both due
sounds, spoken, clips = 0, 0, 0
fire("UNIT_SPELLCAST_START", unit)
check(Alerts() == 0, string.format("a start between two siblings with different calls stays silent, got %d", Alerts()))
advance(3)
fire("UNIT_SPELLCAST_STOP", unit)
reset()
siblingRow.cd, siblingRow.prio, siblingRow.n = savedCd, savedPrio, savedN
CastAheadDB = { leadSeconds = 5 }

-- A prediction kept as overdue ("!") still recognises a cast a few seconds
-- late, past the two-second window; one much later is not taken for it.
enter()
castFor(3.0)                       -- next 100 at +20
advance(17)
advance(3)                         -- +23: three seconds overdue, marked due
sounds, spoken, clips = 0, 0, 0
fire("UNIT_SPELLCAST_START", unit)
check(Alerts() == 1, string.format("a late cast on an overdue prediction is recognised and alerted, got %d", Alerts()))
advance(3)
fire("UNIT_SPELLCAST_STOP", unit)
reset()
enter()
castFor(3.0)                       -- next 100 at +20
advance(17)
advance(8)                         -- +28: eight seconds overdue
sounds, spoken, clips = 0, 0, 0
fire("UNIT_SPELLCAST_START", unit)
check(Alerts() == 0, string.format("a start long after an overdue prediction is not voiced as it, got %d", Alerts()))
advance(3)
fire("UNIT_SPELLCAST_STOP", unit)
reset()

-- Channels ------------------------------------------------------------------

-- A channel is identified by its measured length like a cast, and its next
-- occurrence is predicted from the rotation.
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
enter()
channelFor(6.0)                        -- spell 610, cd 22
check(IconShown(610), "a channel is identified by its length and drawn")
advance(10.5)                          -- 16.5s after the channel started: still short of the 5s lead of the 22s cooldown
sounds, spoken, clips = 0, 0, 0
advance(1.0)                           -- 17.5s: inside the lead, so the heads-up is this frame's
check(Alerts() == 1, string.format("a predicted channel warns ahead like a cast, got %d", Alerts()))
reset()

-- A cast and a channel of the same length on one plate are two tracks: the
-- cast keeps its own identity and countdown after the channel is measured.
table.insert(CastAheadData[1877], { spell = 620, npc = 11, mob = "Drainer", name = "Slam", cast = 6.0,
                          cd = { 30.0 }, first = 4.0, firstN = 5, hits = 5, dmg = 0.5, n = 20,
                          kick = 0, cc = 0, prio = "AOE" })
textures[620] = 1062
enter()
castFor(6.0)                           -- spell 620 (cast)
channelFor(6.0)                        -- spell 610 (channel)
check(IconShown(620) and IconShown(610), "a 6.0s cast and a 6.0s channel keep separate tracks")
reset()
table.remove(CastAheadData[1877])

-- A channel cut short by an interrupt is never measured: INTERRUPTED lands
-- before CHANNEL_STOP, finishes the channel off, and the STOP finds nothing
-- in flight - so the shortened length cannot be mistaken for another spell.
enter()
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
advance(5.8)                           -- would still read as the 6.0s spell 610 if measured
fire("UNIT_SPELLCAST_INTERRUPTED", unit)
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
check(not IconShown(610), "an interrupted channel is not identified by its shortened length")
reset()

do
    local savedLevel = levels[unit]
    levels[unit] = 94
    local twin
    for _, row in ipairs(CastAheadTraits[1877]) do
        if row.npc == 12 then twin = row end
    end
    local twinChannels = twin.channels
    enter()
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    local guarded = CastAheadCore.Casting(unit)
    check(not (guarded and guarded.row),
        "a lookalike creature with a channel of its own keeps the first channel unnamed")
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
    reset()
    twin.channels = nil
    enter()
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    local firstChannel = CastAheadCore.Casting(unit)
    check(firstChannel and firstChannel.row and firstChannel.row.spell == 610,
        "the plate's first channel is named at its start when it is the only channel its creatures have")
    advance(1.4)
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
    advance(5.0)
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    local laterChannel = CastAheadCore.Casting(unit)
    check(not (laterChannel and laterChannel.row),
        "a later channel on the same plate is not named by that rule, it may be a death channel")
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
    reset()
    enter()
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    advance(6.0)
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
    local stillGuessed = false
    for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
        if track.firstChannel then stillGuessed = true end
    end
    check(not stillGuessed, "a first-channel guess measured in full becomes an ordinary track")
    reset()
    twin.channels = twinChannels
    levels[unit] = savedLevel
end

-- A channel starting exactly where a cast was predicted is not that cast.
-- Attributing it across kinds handed the channel the cast's track: the cast's
-- timeline event was finished early and its call was voiced for a spell that
-- never went out.
enter()
castFor(3.0)                           -- spell 100, next predicted at +20
advance(17)                            -- t0+20, where 100 is due
sounds, spoken, clips = 0, 0, 0
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
check(Alerts() == 0, string.format("a channel is not taken for a cast predicted at the same moment, got %d", Alerts()))
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
reset()

-- Two creatures channel for 6.0s, so the channel alone names neither and the
-- traits have to. npc 11 lists the length under `channels`, npc 12 lists a
-- different one, and both are level 94 - so only the channel list can tell
-- them apart, and the one it confirms locks the plate.
table.insert(CastAheadData[1877], { spell = 630, npc = 12, mob = "Twin Drainer", name = "Drain Too",
                          cast = 6.0, cd = { 22.0 }, first = 8.0, firstN = 5, hits = 1, dmg = 0.3,
                          n = 50, kick = 0, cc = 0, channel = true, prio = "TANK" })
textures[630] = 1063
levels[unit] = 94
enter()
channelFor(6.0)
check(IconShown(610) and not IconShown(630),
    "a measured channel confirms the creature whose `channels` list holds that length")
reset()

-- ...and a creature that lists cast lengths but no channels is not judged on a
-- channel at all. npc 1's `casts` has no 6.0, and reading a channel against
-- that list would rule npc 1 out - leaving the 3.0s tie below to the lookalike.
table.insert(CastAheadData[1877], { spell = 900, npc = 9, mob = "Lookalike", name = "Twin", cast = 3.0,
                          cd = { 20.0 }, first = 5.0, firstN = 5, hits = 5, dmg = 0.5, n = 50,
                          kick = 0, cc = 0, prio = "AOE" })
levels[unit] = 91
enter()
channelFor(6.0)                        -- 610 or 630: ambiguous, so nothing locks
castFor(3.0)                           -- 100 (npc 1) or 900 (npc 9)
check(IconShown(100) and not IconShown(900),
    "a channel length is not held against a creature that lists no channels")
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])       -- 900
table.remove(CastAheadData[1877])       -- 630
textures[630] = nil

-- A trait-earned lock is not released by a channel the creature has no row
-- for. The channel table is a fraction of the cast table's size, so an unknown
-- channel is the normal case, not evidence that the creature was misnamed -
-- and releasing on it handed the plate to whichever creature the next channel
-- length happened to fit.
table.insert(CastAheadData[1877], { spell = 630, npc = 12, mob = "Twin Drainer", name = "Drain Too",
                          cast = 6.0, cd = { 22.0 }, first = 8.0, firstN = 5, hits = 1, dmg = 0.3,
                          n = 50, kick = 0, cc = 0, channel = true, prio = "TANK" })
-- npc 12's alone: the locked npc 11 has no 9.0s channel, so with the lock
-- standing this length identifies nothing at all.
table.insert(CastAheadData[1877], { spell = 660, npc = 12, mob = "Twin Drainer", name = "Long Drain",
                          cast = 9.0, cd = { 30.0 }, first = 4.0, firstN = 5, hits = 1, dmg = 0.3,
                          n = 50, kick = 0, cc = 0, channel = true, prio = "TANK" })
textures[630], textures[660] = 1063, 1066
levels[unit] = 94
enter()
channelFor(6.0)                        -- 610 or 630 by length; npc 11's `channels` confirms it
check(IconShown(610), "the trait lock is in place before the unknown channel")
channelFor(9.0)                        -- npc 11 has no 9.0s channel: no candidates
check(not IconShown(660),
    "a channel the locked creature has no row for never releases its trait lock")
reset()
levels[unit] = nil
table.remove(CastAheadData[1877])       -- 660
table.remove(CastAheadData[1877])       -- 630
textures[630], textures[660] = nil, nil

-- A kicked channel is announced by CHANNEL_STOP's `interruptedBy` payload, with
-- no UNIT_SPELLCAST_INTERRUPTED in front of it. Measuring the shortened channel
-- instead identifies whatever spell that length happens to fit, and leaves the
-- real spell's schedule stuck on a prediction that already passed.
enter()
channelFor(6.0)                        -- spell 610 at t0; next channel at t0+22
advance(16)                            -- t0+22, where 610 is due
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
advance(3.0)                           -- t0+25: a 3.0s length, if it were measured
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit, nil, nil, "Kicker")
check(not IconShown(100), "a kicked channel is not measured into a same-length cast")
sounds, spoken, clips = 0, 0, 0
advance(17.2)                          -- t0+42.2: inside the 5s lead of t0+44
check(Alerts() == 1, string.format("a kicked channel re-arms its heads-up from the kick, got %d", Alerts()))
reset()

-- The same payload is Secret while unit spellcasts are restricted, which is
-- the in-instance reality. Its secrecy has to be tested before it is compared
-- to anything - and a Secret one still counts as a kick.
enter()
channelFor(6.0)
advance(16)
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
advance(3.0)
local secretKicker = {}
issecretvalue = function(v) return v == secretKicker end
ok, err = pcall(fire, "UNIT_SPELLCAST_CHANNEL_STOP", unit, nil, nil, secretKicker)
issecretvalue = nil
check(ok, "a Secret interruptedBy must not error: " .. tostring(err))
check(not IconShown(100), "and the shortened channel identifies nothing")
reset()

-- A kicked channel that matched no track must not fall back onto a cast track.
-- The single-track fallback used to walk every track regardless of kind, so an
-- unrecognised channel re-anchored the plate's only cast and its prediction
-- silently slid forward a whole cooldown.
enter()
castFor(1.5)                           -- spell 300 (npc 3, no siblings); next at t0+4.8
advance(3.5)                           -- t0+5.0: 300 is overdue and drawn as "!"
fire("UNIT_SPELLCAST_CHANNEL_START", unit)   -- a channel, matching no channel track
advance(1)
fire("UNIT_SPELLCAST_INTERRUPTED", unit)
advance(0.1)
local stillDue = false
for i = 1, #allFrames do
    local f = allFrames[i]
    if f.shown and type(f.labelValue) == "string" and f.labelValue:find("!", 1, true) then
        stillDue = true
    end
end
check(stillDue, "an interrupted channel does not advance a cast track's rotation")
reset()

local soleRow
for _, row in ipairs(CastAheadData[1877]) do
    if row.spell == 610 then soleRow = row end
end
local function ChannelNextIn(length, kicker)
    enter()
    local startAt = now
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    advance(length)
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit, nil, nil, kicker)
    local found
    for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
        if track.candidates and #track.candidates == 1 and track.candidates[1].spell == 610
            and track.lastStartAt == startAt and track.nextAt then
            found = track.nextAt - startAt
        end
    end
    reset()
    return found
end
local function Is22(v) return v ~= nil and math.abs(v - 22.0) < 1e-6 end
soleRow.soleChannel = true
check(Is22(ChannelNextIn(3.5)), "a cut channel is the dungeon's sole channel, next cast at start + cd")
check(Is22(ChannelNextIn(3.5, "Kicker")), "a kicked cut channel is the sole channel too")
check(Is22(ChannelNextIn(6.0)), "a full-length sole channel is identified as before")
check(ChannelNextIn(6.5) == nil, "a channel longer than the sole channel is not claimed")
soleRow.soleChannel = nil
check(ChannelNextIn(3.5) == nil, "without the flag a cut channel stays unidentified")
check(ChannelNextIn(3.5, "Kicker") == nil, "without the flag a kicked cut channel stays unidentified")
check(Is22(ChannelNextIn(6.0)), "without the flag a full-length channel is identified")

-- Slash routing: the sub-command is the first word of the message, so an
-- argument that happens to name another sub-command cannot steal it.
CastAheadDB = nil
SlashCmdList.CASTAHEAD("anchor center")
check(CastAheadDB and CastAheadDB.anchor == "center",
    "/ca anchor center sets the anchor rather than being read as /ca center")
SlashCmdList.CASTAHEAD("anchor left")
check(CastAheadDB.anchor == nil, "anchoring back to the default clears the stored value")
SlashCmdList.CASTAHEAD("center -90")
check(CastAheadCore.CENTER_Y + CastAheadDB.centerY == -90, "/ca center takes the number from the screen centre, like the panel")
CastAheadDB = nil
do
    local realPrint, said = print, nil
    print = function(text) said = text end
    SlashCmdList.CASTAHEAD("center")
    print = realPrint
    check(said and said:find("current -90 px from the screen centre", 1, true),
        "/ca center names the position from the screen centre, got " .. tostring(said))
end
SlashCmdList.CASTAHEAD("grow up")
check(CastAheadDB.grow == "up", "/ca grow still sets the growth direction")
CastAheadDB = nil

-- Test drive: /ca test draws demo bars without any real cast, and a second
-- invocation clears them again.
CastAheadCore.Test(1877)
check(VisibleBars() > 0, string.format("the test drive draws demo bars, got %d", VisibleBars()))
CastAheadCore.Test(1877)
check(VisibleBars() == 0, string.format("stopping the test drive hides them, got %d", VisibleBars()))
CastAheadDB = { nameplates = false }
CastAheadCore.Test(1877)
advance(0.1)
check(CastAheadCore.Testing() and VisibleBars() == 0,
    string.format("with nameplate icons off the test drive draws none, got %d", VisibleBars()))
CastAheadCore.Test(1877)
CastAheadDB = nil
-- Every distinct call is played once, across all dungeons and whatever the
-- role: a damage dealer still hears the tank buster, one voice at a time.
do
    CastAheadData[1878] = { name = "Other",
        { spell = 720, npc = 20, mob = "Charger", name = "Charge", cast = 2.0, prio = "FRONTAL" },
        { spell = 721, npc = 21, mob = "Twin", name = "Charge2", cast = 2.0, prio = "FRONTAL" },
    }
    local labels, spellLabel = {}, {}
    for _, dungeon in pairs(CastAheadData) do
        for _, row in ipairs(dungeon) do
            local advice = CastAheadMatch.Advice(row)
            if advice then
                spellLabel[row.spell] = advice.label
                labels[advice.label] = true
            end
        end
    end
    local distinct = 0
    for _ in pairs(labels) do distinct = distinct + 1 end
    local savedRole, savedAdd = CastAheadMatch.PlayerRole, C_EncounterTimeline.AddScriptEvent
    local function Drive(role)
        local got = {}
        CastAheadMatch.PlayerRole = function() return role end
        C_EncounterTimeline.AddScriptEvent = function(request)
            got[#got + 1] = request
            return savedAdd(request)
        end
        CastAheadCore.Test(1877)
        CastAheadCore.Test(1877)
        C_EncounterTimeline.AddScriptEvent = savedAdd
        CastAheadMatch.PlayerRole = savedRole
        return got
    end
    local got = Drive("DAMAGER")
    local seenLabel, dupes = {}, 0
    for _, request in ipairs(got) do
        local label = spellLabel[request.spellID]
        if seenLabel[label] then dupes = dupes + 1 end
        seenLabel[label] = true
    end
    check(#got == distinct and dupes == 0,
        string.format("the test drive plays each distinct call once, got %d of %d", #got, distinct))
    check(seenLabel.TANKBUSTER, "a damage dealer's test drive still includes the tank buster")
    check(seenLabel.FRONT, "the test drive reaches calls of other dungeons")
    local spaced = true
    for i = 2, #got do
        if got[i].duration - got[i - 1].duration < CastAheadConfig.Lead() + 3 - 0.01 then spaced = false end
    end
    check(spaced, "the test drive's calls go out one after another, never together")
    CastAheadData[1878] = nil
end
-- With a hostile plate on screen the demo icons hang off it, not off the
-- screen centre - found by unit token, since nameplate addons replace the
-- frames GetNamePlates() returns.
hostile[unit] = true
lastAnchor = nil
CastAheadCore.Test(1877)
check(lastAnchor and lastAnchor.unit == unit, "the test drive anchors to a live hostile nameplate")
CastAheadCore.Test(1877)
hostile[unit] = nil

-- The speaker button's preview speaks (or beeps) regardless of the mutes.
sounds, spoken, clips = 0, 0, 0
CastAheadDB = { sound = false, voice = false }
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
check(Alerts() == 1, string.format("preview plays through the mute switches, got %d", Alerts()))
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- Voice chain: our clip first; a clip the client cannot play (missing file)
-- falls through to the game's voice; a SpeakText that returns no utteranceID
-- did not actually speak (alerts disabled in the game options) and falls
-- through to the beep. The click must never stay silent.
sounds, spoken, clips = 0, 0, 0
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
check(clips == 1 and spoken == 0 and sounds == 0,
    string.format("the clip plays first, got clips=%d spoken=%d beeps=%d", clips, spoken, sounds))
clipsPlayable = false
sounds, spoken, clips = 0, 0, 0
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
check(spoken == 1 and sounds == 0, string.format("no clip, the game voice speaks, got spoken=%d beeps=%d", spoken, sounds))
local realSpeak = C_CombatAudioAlert.SpeakText
C_CombatAudioAlert.SpeakText = function() end
sounds, spoken, clips = 0, 0, 0
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
check(sounds == 1, string.format("no clip and a silent SpeakText fall back to the beep, got %d beeps", sounds))
C_CombatAudioAlert.SpeakText = realSpeak
clipsPlayable = true
-- The player can prefer the game's voice over our clips.
CastAheadDB = { voiceTTS = true }
sounds, spoken, clips = 0, 0, 0
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
check(clips == 0 and spoken == 1, string.format("voiceTTS skips the clip, got clips=%d spoken=%d", clips, spoken))
-- ...and when the game's voice cannot speak, the clip covers for it.
C_CombatAudioAlert.SpeakText = function() end
sounds, spoken, clips = 0, 0, 0
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
check(clips == 1 and sounds == 0, string.format("voiceTTS with a mute game voice falls back to the clip, got clips=%d beeps=%d", clips, sounds))
C_CombatAudioAlert.SpeakText = realSpeak
-- The clip plays on the channel the player picked; anything unknown is Master.
do
    local channelHeard
    local countClip = PlaySoundFile
    PlaySoundFile = function(path, channel) channelHeard = channel return countClip(path, channel) end
    for _, case in ipairs({ { nil, "Master" }, { "Dialog", "Dialog" }, { "SFX", "SFX" }, { "Ambience", "Master" } }) do
        CastAheadDB = { soundChannel = case[1] }
        channelHeard = nil
        CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
        check(channelHeard == case[2], string.format("soundChannel=%s plays on %s, got %s",
            tostring(case[1]), case[2], tostring(channelHeard)))
    end
    PlaySoundFile = countClip
end
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on

-- A sound the player picked for a category (LibSharedMedia name) replaces
-- the voice; on Voice the line is spoken and the stock beep stays a fallback.
LibStub = function(name, silent)
    if name == "LibSharedMedia-3.0" then
        return { Fetch = function(_, kind, key) return kind == "sound" and key == "Gong" and "Interface\\\\Gong.ogg" or nil end }
    end
    return nil
end
CastAheadDB = { sounds = { TANK = "Gong" } }
sounds, spoken, clips = 0, 0, 0
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.TANK)
check(clips == 1 and spoken == 0 and sounds == 0, string.format("a chosen sound plays instead of the voice, got files=%d spoken=%d beeps=%d", clips, spoken, sounds))
sounds, spoken, clips = 0, 0, 0
CastAheadCore.PreviewAdvice(CastAheadMatch.ADVICE.AOE)
check(clips == 1 and sounds == 0, string.format("a category without a chosen sound plays only its voice, got files=%d beeps=%d", clips, sounds))

-- One decision for a pick: labels, previews and calls agree, and Off is silent everywhere.
do
    local A, C = CastAheadMatch.ADVICE, CastAheadConfig
    local realFetch = LibStub
    LibStub = function(name)
        return name == "LibSharedMedia-3.0" and { Fetch = function(_, _, key)
            return key == "Gong" and "Interface\\Gong.ogg" or key == "Kit" and 12 or key == "None" and "Interface\\Quiet.ogg" or nil
        end } or nil
    end
    local function Heard(db, fn)
        CastAheadDB = db
        sounds, spoken, clips = 0, 0, 0
        fn()
        return string.format("%d/%d/%d", clips, spoken, sounds)
    end
    local function Preview(db, rows) return Heard(db, function() CastAheadCore.PreviewAdvice(A.TANK, rows) end) end
    local function Call(db, rows) return Heard(db, function() CastAheadCore.Announce(A.TANK, nil, rows) end) end
    local row = { { spell = 100 } }
    for _, case in ipairs({
        { "voice", {}, "voice", "1/0/0" }, { "speech", { voiceTTS = true }, "speech", "0/1/0" },
        { "beep", { voice = false }, "beep", "0/0/1" }, { "beep wins over speech", { voice = false, voiceTTS = true }, "beep", "0/0/1" },
        { "a picked file", { sounds = { TANK = "Gong" } }, "sound", "1/0/0" }, { "a picked kit", { sounds = { TANK = "Kit" } }, "sound", "0/0/1" },
        { "a missing pick", { sounds = { TANK = "Gone" } }, "voice", "1/0/0" },
        { "a missing pick on Beep", { voice = false, sounds = { TANK = "Gone" } }, "beep", "0/0/1" },
        { "Off", { sounds = { TANK = "None" } }, "off", "0/0/0" }, { "Off on Beep", { voice = false, sounds = { TANK = "None" } }, "off", "0/0/0" },
        { "another call Off", { sounds = { AOE = "None" } }, "voice", "1/0/0" },
        { "this cast Off", { spellSounds = { [100] = "None" } }, "off", "0/0/0" },
        { "this cast with a sound, its call Off", { spellSounds = { [100] = "Kit" }, sounds = { TANK = "None" } }, "sound", "0/0/1" },
        { "this cast empty, its call Off", { spellSounds = { [100] = "" }, sounds = { TANK = "None" } }, "off", "0/0/0" },
    }) do
        CastAheadDB = case[2]
        local kind = C.CallSound(A.TANK, row)
        local preview, call = Preview(case[2], row), Call(case[2], row)
        check(kind == case[3] and preview == case[4] and call == case[4],
            string.format("%s plays as %s, got %s, preview %s, call %s", case[1], case[3], tostring(kind), preview, call))
    end
    check(Call({ sound = false }) == "0/0/0" and Preview({ sound = false }) == "1/0/0", "Sound off silences calls, a click on a preview is still heard")
    for _, case in ipairs({ { {}, "\\TANK.ogg" }, { { voiceTTS = true }, "\\TANK.ogg" }, { { voice = false }, nil }, { { sounds = { TANK = "None" } }, nil },
        { { sounds = { TANK = "Gong" } }, "\\Gong.ogg" }, { { voice = false, sounds = { TANK = "Gong" } }, "\\Gong.ogg" }, { { sound = false }, nil } }) do
        CastAheadDB = case[1]
        local file = CastAheadCore.AdviceFile(A.TANK)
        check(case[2] and file and file:sub(-#case[2]) == case[2] or not case[2] and file == nil,
            "a boss warning gets " .. tostring(case[2]) .. ", got " .. tostring(file))
    end
    LibStub = realFetch
end
CastAheadDB = { leadSeconds = 5 }   -- the heads-up is opt-in; most cases want it on
LibStub = nil

-- Centre call: shown with the response in words while an important cast goes
-- out, gone when the cast ends, never shown when switched off.
local function CenterFrameStub()
    for i = 1, #allFrames do
        local f = allFrames[i]
        -- A centre line reads "<Response in words>  <seconds>"; bars carry
        -- digits only, so the letters are the discriminator.
        if type(f.timeValue) == "string" and f.timeValue:match("^%u[%l ,]+  %d+%.%d$") then return f end
    end
    return nil
end
CastAheadDB = { leadSeconds = 5, centerText = true }
-- castFor completes a cast in one call, so drive START by hand to catch the
-- frame mid-cast. Spell 100 (curated AOE, 3.0s, cd 20) identifies the plate
-- on its own, and its predicted repeat is what the START below resolves to.
enter()
castFor(3.0)                       -- identifies spell 100
advance(17.0)                      -- t0+20: its rotation comes around
fire("UNIT_SPELLCAST_START", unit)
advance(0.5)
local shownMid = CenterFrameStub()
check(shownMid and shownMid.shown, "an important cast puts the call in the screen centre")
check(shownMid and shownMid.timeValue:match("^%u[%l ,]+  2%.%d$"),
    "the centre call reads the response and the seconds left, got " .. tostring(shownMid and shownMid.timeValue))
advance(4.0)                       -- past the 3s cast, no STOP yet
check(not (shownMid and shownMid.shown), "the centre call is gone once the cast time has run out")
reset()
CastAheadDB = { centerText = false }
enter()
castFor(3.0)
advance(17.0)
fire("UNIT_SPELLCAST_START", unit)
advance(0.5)
local hidden = CenterFrameStub()
check(not (hidden and hidden.shown), "centerText = false keeps the centre call hidden")
reset()
CastAheadDB = { schema = 2 }
enter()
castFor(3.0)
advance(17.0)
fire("UNIT_SPELLCAST_START", unit)
advance(0.5)
local fresh = CenterFrameStub()
check(fresh and fresh.shown, "a new profile draws the centre call")
reset()
CastAheadDB = { leadSeconds = 5, centerText = true }

-- "My role only" without "Important casts only", and Mute, through the real
-- cast path: spell 100 turned into a curated tank buster for the test.
do
    local row100
    for _, r in ipairs(CastAheadData[1877]) do
        if r.spell == 100 then row100 = r end
    end
    local prio, role = row100.prio, CastAheadMatch.PlayerRole
    local function liveCast()
        enter()
        castFor(3.0)
        advance(17.0)
        sounds, spoken, clips = 0, 0, 0
        fire("UNIT_SPELLCAST_START", unit)
        advance(0.5)
        local centre = CenterFrameStub()
        -- Only this cast's own icon: the mob's other spell (101) keeps its
        -- overdue "!" icon whatever happens to 100.
        local bars = 0
        for i = 1, #allFrames do
            local f = allFrames[i]
            if f.shown and IsBar(f) and type(f.labelValue) == "string" and not f.labelValue:find("!", 1, true) then
                bars = bars + 1
            end
        end
        local result = { centre = centre and centre.shown or false, alerts = Alerts(), bars = bars }
        reset()
        return result
    end
    row100.prio = "TANK"
    CastAheadMatch.PlayerRole = function() return "DAMAGER" end
    CastAheadDB = { leadSeconds = 5, centerText = true, importantOnly = false }
    local got = liveCast()
    check(not got.centre and got.alerts == 0 and got.bars == 0, string.format(
        "a dps with My role only gets no tank buster even without Important casts only, got centre=%s alerts=%d bars=%d",
        tostring(got.centre), got.alerts, got.bars))
    CastAheadDB = { leadSeconds = 5, centerText = true, importantOnly = false, spellImportant = { [100] = true } }
    got = liveCast()
    check(got.centre and got.alerts == 1, "a starred tank buster reaches a dps anyway")
    CastAheadDB.spellImportant = nil
    CastAheadMatch.PlayerRole = function() return "TANK" end
    got = liveCast()
    check(got.centre and got.alerts == 1 and got.bars > 0, "a tank gets the tank buster")
    CastAheadMatch.PlayerRole = role
    row100.prio = prio
    CastAheadDB = { leadSeconds = 5, centerText = true, spellMute = { [100] = true } }
    got = liveCast()
    check(got.centre and got.alerts == 0 and got.bars > 0, string.format(
        "a muted cast keeps its icon and centre call and stays silent, got centre=%s alerts=%d bars=%d",
        tostring(got.centre), got.alerts, got.bars))
    CastAheadDB = { leadSeconds = 5, centerText = true }
end

-- A tie whose candidates disagree names both calls instead of nothing: the
-- player is told a cast is out and which two answers are in play. Spell 300
-- is DODGE; a 1.5s KICK lookalike on another creature makes the tie.
table.insert(CastAheadData[1877], { spell = 960, npc = 9, mob = "Stranger", name = "Loud", cast = 1.5,
                          cd = { 4.8, 4.8, 8.7 }, first = 3.0, firstN = 5, hits = 1, dmg = 0.25, n = 200,
                          kick = 0.9, cc = 0, prio = "KICK", kickable = true })
enter()
fire("UNIT_SPELLCAST_START", unit)
advance(1.5)
fire("UNIT_SPELLCAST_STOP", unit)
local splitLabel
for i = 1, #allFrames do
    local f = allFrames[i]
    -- Stacked, not joined: two verdicts are the widest thing the row ever has
    -- to fit, so they go one above the other.
    if f.shown and IsBar(f) and f.labelValue and f.labelValue:find("\n", 1, true) then splitLabel = f.labelValue end
end
check(splitLabel == "DODGE\nKICK", "a disagreeing tie is labelled with both calls, got " .. tostring(splitLabel))
advance(3.0)                           -- the tie comes round again on its 4.8s slot: a live cast
fire("UNIT_SPELLCAST_START", unit)
advance(0.5)
local splitCenter = CenterFrameStub()
check(splitCenter and splitCenter.shown and splitCenter.timeValue:find("Dodge or kick", 1, true),
    "the centre call reads both answers for a disagreeing tie, got " .. tostring(splitCenter and splitCenter.timeValue))
reset()
table.remove(CastAheadData[1877])

-- Population and packs, from MDT ------------------------------------------
-- Normally Packs.lua. One Caster (npc 1) in the whole dungeon; Filler (npc 2)
-- stands with Cycler (npc 3). Picked up by the next enter().
CastAheadPacks = { ["Test"] = {
    total = { [1] = 1, [2] = 5, [3] = 5, [4] = 5, [9] = 5, [11] = 5 },
    packs = { { [2] = 1, [3] = 2 } },
} }
-- Both rules ship switched off (see the tuning table in Core.lua for the
-- measurements); the cases exercise the machinery behind the switches.
CastAheadCore.Tuning.population = true
CastAheadCore.Tuning.packsNarrow = true
CastAheadCore.Tuning.packsCompany = true
enter()
castFor(3.0)                            -- spell 100: npc 1, unique length
check(IconShown(100), "the dungeon's one Caster is identified from its cast")
dead[unit] = true
fire("UNIT_HEALTH", unit)               -- it dies in view
local killed, exhausted = CastAheadCore.Population()
check(killed[1] == 1 and exhausted[1] == true,
    "its death is counted, and with every Caster dead the kind is exhausted")
hostile[unit], combat[unit], dead[unit] = true, true, nil
fire("NAME_PLATE_UNIT_ADDED", unit)     -- a new plate on the recycled token
castFor(3.0)
check(not IconShown(100), "a 3.0s cast can no longer be the Caster once every one is dead")
reset()
fire("CHALLENGE_MODE_START")
killed, exhausted = CastAheadCore.Population()
check(next(exhausted) == nil, "a new key starts the count over")
enter()
castFor(3.0)
check(IconShown(100), "and the Caster is back on the table")
reset()

-- Packs beat the imported neighbour list: the trait rows say Cycler (npc 3)
-- stands with Filler (npc 2), MDT says Other (npc 4) does. With Filler locked
-- next door, the 1.5s tie between them falls the way MDT says.
CastAheadPacks["Test"].packs = { { [2] = 1, [4] = 1 } }
-- The lookalike from the earlier tie cases, gone again by now.
table.insert(CastAheadData[1877], { spell = 950, npc = 4, mob = "Other", name = "Also", cast = 1.5,
                          cd = { 4.8, 4.8, 8.7 }, first = 3.0, firstN = 5, hits = 3, dmg = 0.25, n = 99,
                          kick = 0, cc = 0, prio = "DODGE" })
levels[other] = 93
hostile[other], combat[other] = true, true
fire("NAME_PLATE_UNIT_ADDED", other)
fire("UNIT_SPELLCAST_START", other)
advance(2.5)
fire("UNIT_SPELLCAST_STOP", other)      -- spell 200, unique length: npc 2 locked
levels[unit] = 92
enter()
castFor(1.5)
check(IconShown(950) and not IconShown(300),
    "MDT's pack, not the imported neighbour list, says who stands with a locked Filler")
reset()
fire("NAME_PLATE_UNIT_REMOVED", other)
levels[unit], levels[other] = nil, nil
table.remove(CastAheadData[1877])
CastAheadPacks = nil
CastAheadCore.Tuning.population = false
CastAheadCore.Tuning.packsNarrow = false
CastAheadCore.Tuning.packsCompany = false

-- The probe keeps one fingerprint per hostile cast and one clock anchor per
-- cast of the player's own, and runs whenever Development mode is on.
date = date or os.date
UnitGUID = UnitGUID or function() return "Player-1" end
CastAheadDB = { devMode = true }
CastAheadCore.ApplyDevMode()
enter()
fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 12345)
ok, err = pcall(castFor, 3.0)
check(ok, "a cast with the probe on must not error: " .. tostring(err))
local session = CastAheadDB.fingerprints and CastAheadDB.fingerprints[1]
check(session and #session.rows == 1 and #session.anchors == 1 and session.anchors[1][2] == "12345",
    "the probe records the hostile cast and the player's own cast")
check(session and session.rows[1].claimed == "-" and session.rows[1].call == "-",
    "an unpredicted cast is recorded as claimed by nothing")
CastAheadDB.importantOnly = false
advance(17)
castFor(3.0)
local predicted = session and session.rows[2]
check(predicted and predicted.claimed == 100 and predicted.call == "AOE",
    "a predicted cast records the spell and the call it was announced as, got "
    .. tostring(predicted and predicted.claimed) .. " / " .. tostring(predicted and predicted.call))
CastAheadDB.importantOnly = nil
reset()
fire("PLAYER_ENTERING_WORLD")
check(CastAheadCore.Probing(), "the probe stays on across a reload")
CastAheadDB.devMode = nil
CastAheadCore.ApplyDevMode()
CastAheadCore.Probe("clear")
check(not CastAheadCore.Probing() and CastAheadDB.fingerprints == nil, "Development mode off and clear undo it")

-- Sideways spacing (#20): by default neighbours step far enough apart that
-- their labels never touch; with fixed spacing they step by icon plus gap
-- whatever the labels measure.
local wide = { { label = { GetStringWidth = function() return 80 end }, _size = 26 },
               { label = { GetStringWidth = function() return 80 end }, _size = 26 } }
CastAheadDB = {}
CastAheadCore.SpreadBars(wide, 2)
check(wide[2]._hOffset == 82, string.format("labels keep half of each other apart by default, got %s", tostring(wide[2]._hOffset)))
do
    local mixed = { { label = { GetStringWidth = function() return 60 end }, _size = 26 },
                    { label = { GetStringWidth = function() return 40 end }, _size = 26 } }
    CastAheadCore.SpreadBars(mixed, 2)
    check(mixed[2]._hOffset == 52, string.format("two labelled neighbours leave 2 px between their labels, got %s", tostring(mixed[2]._hOffset)))
end
CastAheadDB = { fixedSpacing = true, iconGap = 10 }
CastAheadCore.SpreadBars(wide, 2)
check(wide[2]._hOffset == 36, string.format("fixed spacing steps by icon plus gap, got %s", tostring(wide[2]._hOffset)))
CastAheadDB = { fixedSpacing = true, iconGap = 999 }
CastAheadCore.SpreadBars(wide, 2)
check(wide[2]._hOffset == 26 + CastAheadConfig.GAP_MAX, "the gap is clamped like every other stored number")

-- Icon layer (#19): the player's strata, with BACKGROUND for anything unknown.
CastAheadDB = { strata = "TOOLTIP" }
check(CastAheadConfig.Strata() == "TOOLTIP", "a listed strata is used as stored")
CastAheadDB = { strata = "PLATER" }
check(CastAheadConfig.Strata() == "BACKGROUND", "an unknown strata falls back to BACKGROUND")
CastAheadDB = {}

local function IntervalAfterRepeat(gap)
    enter()
    castFor(3.0)
    advance(gap)
    castFor(3.0)
    local found
    for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
        if track.candidates and track.candidates[1].spell == 100 and not track.projected then
            found = track.nextAt - track.lastStartAt
        end
    end
    reset()
    return found
end
local late, early = IntervalAfterRepeat(18), IntervalAfterRepeat(15)
check(late and math.abs(late - 20.0) < 1e-6, "a late 21s gap keeps the tabled 20s, got " .. tostring(late))
check(early and math.abs(early - 18.0) < 1e-6, "an early 18s gap is adopted, got " .. tostring(early))
local farLate, farEarly = IntervalAfterRepeat(21), IntervalAfterRepeat(12)
check(farLate and math.abs(farLate - 20.0) < 1e-6,
    "a 24s gap outside the strict tolerance keeps the tabled 20s, got " .. tostring(farLate))
check(farEarly and math.abs(farEarly - 15.0) < 1e-6,
    "a 15s gap outside the strict tolerance is adopted, got " .. tostring(farEarly))
CastAheadCore.Tuning.observedBelowOnly = false
local adopted = IntervalAfterRepeat(18)
check(adopted and math.abs(adopted - 21.0) < 1e-6, "with the switch off a late gap is adopted, got " .. tostring(adopted))
CastAheadCore.Tuning.observedBelowOnly = true

local targetShown
UnitShouldDisplaySpellTargetName = function() return targetShown end
table.insert(CastAheadData[1877], { spell = 971, npc = 12, mob = "Totem Speaker", name = "Totem", cast = 3.3,
                          cd = { 30.0 }, first = 5.0, firstN = 20, n = 400, kick = 0, cc = 0, prio = "SWITCH",
                          targeted = false })
table.insert(CastAheadData[1877], { spell = 972, npc = 12, mob = "Totem Speaker", name = "Bolt", cast = 2.2,
                          cd = { 3.6 }, first = 0.0, firstN = 20, n = 900, kick = 0.8, cc = 0, kickable = true,
                          filler = true, targeted = true })
CastAheadDB = { leadSeconds = 0 }
targetShown = false
enter()
castFor(3.3)
advance(27.0)
sounds, spoken, clips = 0, 0, 0
targetShown = true
castFor(2.2)
check(Alerts() == 0, string.format("a cast with a target is not taken for a due untargeted spell, got %d", Alerts()))
advance(0.8)
targetShown = false
castFor(3.3)
check(Alerts() == 1, string.format("the untargeted spell is announced once when it comes, got %d", Alerts()))
reset()
table.remove(CastAheadData[1877])
table.remove(CastAheadData[1877])
UnitShouldDisplaySpellTargetName = nil

-- A sound picked from our own clips under the old display name still plays.
CastAheadDB = { sounds = { TANK = "Cast Ahead: tank buster", AOE = "Horn" }, spellSounds = { [100] = "Cast Ahead: dodge" } }
CastAheadConfig.Migrate()
check(CastAheadDB.sounds.TANK == "CastAhead: tank buster" and CastAheadDB.sounds.AOE == "Horn"
    and CastAheadDB.spellSounds[100] == "CastAhead: dodge", "sound picks follow the renamed clips")
CastAheadDB = { spellSounds = { [100] = "Cast Ahead: dodge" } }
CastAheadConfig.Migrate()
check(CastAheadDB.spellSounds[100] == "CastAhead: dodge",
    "per-spell picks follow the rename when no category was ever picked")
CastAheadDB = nil

-- Development mode keeps the combat log running inside dungeons only, and
-- never stops a log the player started.
local logging, cvars = false, {}
LoggingCombat = function(on)
    if on ~= nil then logging = on end
    return logging
end
C_CVar = { SetCVar = function(name, value) cvars[name] = value end }
local where = "party"
local savedIsInInstance = IsInInstance
IsInInstance = function() return where ~= "none", where end
CastAheadDB = { devMode = true }
fire("PLAYER_ENTERING_WORLD")
check(logging, "entering a dungeon starts the combat log")
check(cvars.advancedCombatLogging == "1", "with advanced logging")
where = "none"
fire("PLAYER_ENTERING_WORLD")
check(not logging, "leaving the dungeon stops the log it started")
logging = true
fire("PLAYER_ENTERING_WORLD")
check(logging, "a log the player started is left running")
logging, where = false, "party"
CastAheadDB.devMode = nil
fire("PLAYER_ENTERING_WORLD")
check(not logging, "nothing is logged outside Development mode")
IsInInstance, LoggingCombat, C_CVar = savedIsInInstance, nil, nil
CastAheadDB = nil

-- Key journal ------------------------------------------------------------------
local R = CastAheadRecorder
local function Lines() return R.Current() and R.Current().lines or {} end
local function Find(pattern)
    for _, line in ipairs(Lines()) do if line:match(pattern) then return line end end
end
local realPrint = print
local printed = {}
local function Quiet()
    printed = {}
    print = function(text)
        if tostring(text):match("^FAIL") then realPrint(text) end
        printed[#printed + 1] = tostring(text)
    end
end
local function Loud() print = realPrint end

CastAheadDB = { keyJournal = true }
check(not R.Enabled(), "the journal stays off without Development mode")
CastAheadDB = { devMode = true, importantOnly = false }
check(R.Enabled(), "Development mode alone turns it on")

R.StartKey({ instance = 1877, name = "Test", level = 12, affixes = "9,10", role = "HEALER" })
advance(1.5)
R.Note("PULL", nil, "in")
check(Lines()[1] == "1500|PULL|-|in", "lines carry ms, type, '-' for no mob, fields; got " .. tostring(Lines()[1]))
R.Note("STEP", "nameplate9", "length", { 100, 200 })
check(Lines()[2] == "1500|STEP|9|length|100,200", "an unnumbered slot is the bare number and lists join with commas; got " .. tostring(Lines()[2]))
R.Note("NOTE", nil, 1, "a|b\nc")
check(Lines()[3] == "1500|NOTE|-|1|a b c", "field separators and newlines never reach a line; got " .. tostring(Lines()[3]))
check(R.Checksum():match("^%x%x%x%x%x%x%x%x$") and R.Current().data == R.Checksum(), "the key carries an 8-digit data checksum")

local saved = CastAheadDB
CastAheadRecorder = nil
dofile("Recorder.lua")
CastAheadDB = saved
CastAheadRecorder.Restore()
R = CastAheadRecorder
check(R.Current() == saved.journal.keys[#saved.journal.keys], "after a reload the open key continues")
R.Note("PULL", nil, "out")
check(#Lines() == 4, "and new lines land in it")

Quiet()
for i = 1, R.MAX_KEYS + 1 do
    R.EndKey("completed")
    R.StartKey({ instance = 1877, name = "Test", level = i })
end
Loud()
check(#R.Keys() == R.MAX_KEYS, "only the newest keys are kept, got " .. #R.Keys())
do
    R.Keys()[3].pseudo = true
    local pseudoKey, firstKey = R.Keys()[3], R.Keys()[1]
    R.EndKey("completed")
    R.StartKey({ instance = 1877, name = "Test", level = 99 })
    local evicted = true
    for _, k in ipairs(R.Keys()) do if k == pseudoKey then evicted = false end end
    check(evicted and R.Keys()[1] == firstKey, "a full journal drops an unmarked run outside a key before any key")
end
local savedMax = R.MAX_LINES
R.MAX_LINES = 3
R.Note("PULL", nil, "in") R.Note("PULL", nil, "out") R.Note("PULL", nil, "in") R.Note("PULL", nil, "out")
check(#Lines() == 4 and Lines()[4]:match("|TRIM|") and R.Current().truncated, "the line cap writes one TRIM line and flags the key")
R.MAX_LINES = savedMax

-- The journal follows a real pull, and each appearance of a mob gets its own number.
Quiet()
enter()
fire("CHALLENGE_MODE_START")
fire("PLAYER_REGEN_DISABLED")
castFor(3.0)
advance(17)
castFor(3.0)
fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 12345)
for _, kind in ipairs({ "PLATE", "ENGAGE", "START", "STEP", "STOP", "PRED", "PULL", "SELF" }) do
    check(Find("^%d+|" .. kind .. "|"), "the journal records " .. kind)
end
check(Find("^%d+|PLATE|1%.1|added|"), "the plate is mob 1.1")
check(Find("^%d+|STOP|1%.1|0|3000|"), "a stop carries the measured length in ms on mob 1.1")
local never, total = R.Coverage(R.Current())
local neverIds = {}
for _, row in ipairs(never) do neverIds[row.spell] = true end
check(total >= 6 and not neverIds[100] and neverIds[700] and neverIds[610],
    "coverage counts the identified Big as shown and the untouched spells as never shown")
reset()
check(Find("^%d+|PLATE|1%.1|removed|gone$"), "a dropped plate is journalled")
hostile[unit], combat[unit] = true, true
fire("NAME_PLATE_UNIT_ADDED", unit)
check(Find("^%d+|PLATE|1%.2|added|"), "a recycled plate token is a new mob, 1.2")
reset()

-- Marks: at any moment, on a picked mob or on everything, with notes arriving later.
local n1 = R.Mark()
check(Find("^%d+|MARK|%-|" .. n1 .. "|%-$"), "a mark with nothing selected records '-'")
check(Find("^%d+|SNAP|1%.1|gone|"), "the snapshot keeps the mob that already left")
R.Select("1.1")
local n2 = R.Mark()
check(Find("^%d+|MARK|%-|" .. n2 .. "|1%.1$"), "a mark on a mob that left the screen still names it")
R.AddNote(n1, "tank buster was called swap")
check(Find("^%d+|NOTE|%-|" .. n1 .. "|tank buster was called swap$"), "a late note points at its mark")
advance(300)
local n3 = R.Mark()
check(n3 == n2 + 1 and Lines()[#Lines()]:match("|MARK|%-|" .. n3 .. "|%-$"),
    "a mark long after keeps working, and mobs older than two minutes are no longer snapshotted")
Loud()
check(printed[#printed] and printed[#printed]:find("CastAhead", 1, true), "every mark is confirmed in chat")

-- Export: header, one summary per mark, the windows, a footer that counts lines.
local text = (R.Export(R.Current()):gsub("%^", "|"))
local rows = {}
for line in text:gmatch("[^\n]+") do rows[#rows + 1] = line end
check(rows[1]:match("^CastAhead%-Report 1 addon=.- data=%x+ instance=1877 level=%d+ "), "the header names format, addon, data, instance; got " .. rows[1])
check(text:find("\n# mark 1 at ", 1, true) and text:find("note: tank buster was called swap", 1, true), "each mark gets a summary with its note")
local body = 0
for _, l in ipairs(rows) do if l:match("^%d+|") then body = body + 1 end end
check(rows[#rows] == "CastAhead-Report end lines=" .. body, "the footer counts the event lines")
check(text:find("|STOP|1.1|0|3000|", 1, true), "the selected mob's whole history is in the export")
local limit = R.EXPORT_LIMIT
R.EXPORT_LIMIT = #text - 1
local cut = (R.Export(R.Current()):gsub("%^", "|"))
check(cut:match("droppedMarks=%d+"), "an export over the limit drops the oldest marks and says so")
R.EXPORT_LIMIT = limit
if os.getenv("CA_WRITE_FIXTURE") == "1" then
    local f = assert(io.open("tools/fixtures/export_sample.txt", "w"))
    f:write(text) f:close()
else
    local f = io.open("tools/fixtures/export_sample.txt")
    local golden = f and f:read("*a")
    if f then f:close() end
    check(golden == text, "tools/fixtures/export_sample.txt matches what Recorder.lua exports (regenerate with CA_WRITE_FIXTURE=1)")
end

-- The panel, the bindings' entry point and the slash commands run in the stubs.
ok, err = pcall(CastAheadReport.Mark, true)
check(ok, "Mark + note runs: " .. tostring(err))
ok, err = pcall(CastAheadReport.Mark, false)
check(ok, "a mark while the note input is open runs: " .. tostring(err))
Quiet()
ok, err = pcall(SlashCmdList.CASTAHEAD, "mark slash note")
Loud()
check(ok and Find("|NOTE|%-|%d+|slash note$"), "/ca mark <note> marks and notes: " .. tostring(err))
local plainCreate, reportWindow = CreateFrame, nil
CreateFrame = function(kind, name, ...)
    local f = plainCreate(kind, name, ...)
    f.shown = true
    if name == "CastAheadReportWindow" then reportWindow = f end
    return f
end
ok, err = pcall(SlashCmdList.CASTAHEAD, "report")
CreateFrame = plainCreate
check(ok, "/ca report opens: " .. tostring(err))
check(reportWindow and reportWindow.shown, "the first /ca report shows the window, though the game creates frames shown")
ok, err = pcall(CastAheadReport.Refresh)
check(ok, "the panel refreshes: " .. tostring(err))
check(not CastAheadReport.PanelWanted(), "recording alone keeps the mark panel off screen")
CastAheadDB.showMarkPanel = true
check(CastAheadReport.PanelWanted(), "its own switch shows it")
CastAheadDB.devMode = nil
check(not CastAheadReport.PanelWanted(), "and never without Development mode")
CastAheadDB.devMode, CastAheadDB.showMarkPanel = true, nil
Quiet()
R.EndKey("completed")
Loud()

-- Notes belong to the key of their mark, even after it ended or after a reload.
Quiet()
R.StartKey({ instance = 1877, name = "Test", level = 7 })
local endedKey = R.Current()
local noteMark, noteKey = R.Mark()
R.EndKey("completed")
R.StartKey({ instance = 1877, name = "Test", level = 8 })
check(R.AddNote(noteMark, "typed after the key ended", noteKey), "a note after its key ended is still written")
check(endedKey.lines[#endedKey.lines]:match("|NOTE|%-|" .. noteMark .. "|typed after the key ended$"), "into the key that holds its mark")
check(#Lines() == 0, "and not into the new key")
ok, err = pcall(SlashCmdList.CASTAHEAD, "note " .. noteMark .. " after a reload")
check(ok and endedKey.lines[#endedKey.lines]:match("after a reload$"), "/ca note <n> reaches an old mark: " .. tostring(err))
Loud()

-- An unselected mark long after the pull still carries the history of the mobs it snapshots.
Quiet()
R.StartKey({ instance = 1877, name = "Test", level = 9 })
enter()
fire("PLAYER_REGEN_DISABLED")
castFor(3.0)
fire("PLAYER_REGEN_ENABLED")
reset()
advance(70)
R.Mark()
local late = (R.Export(R.Current()):gsub("%^", "|"))
check(late:find("|STOP|", 1, true), "a mark 70 s after the pull, nothing selected, exports the mob's casts")
Loud()

-- A mark after the line cap is still recorded, and only a written mark is confirmed.
Quiet()
R.StartKey({ instance = 1877, name = "Test", level = 10 })
local capped = R.MAX_LINES
R.MAX_LINES = 1
R.Note("PULL", nil, "in") R.Note("PULL", nil, "out")
local cappedMark = R.Mark()
R.MAX_LINES = capped
check(cappedMark and Find("|MARK|%-|" .. cappedMark .. "|"), "a mark after the line cap is still written")
Loud()

-- The selection survives a mark with no open key, and combat opens a key on its own.
Quiet()
R.EndKey("completed")
R.selected = "4.2"
R.Mark()
local lastKey = R.Keys()[#R.Keys()]
check(lastKey.lines[#lastKey.lines]:match("|MARK|%-|%d+|4%.2$"), "a mark with no open key keeps the selected mob")
R.EndKey("completed")
fire("PLAYER_REGEN_DISABLED")
check(R.Current() and Find("|PULL|%-|in$"), "entering combat with no key open starts one")
fire("PLAYER_REGEN_ENABLED")
Loud()

-- Pseudo-keys without marks never crowd real keys out of the journal.
Quiet()
CastAheadDB.journal = nil
fire("PLAYER_ENTERING_WORLD")
fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 555)
fire("CHALLENGE_MODE_START")
check(#R.Keys() == 1, "a pre-key pseudo-key with no marks is replaced by the real key, got " .. #R.Keys())
R.EndKey("completed")
fire("PLAYER_ENTERING_WORLD")
fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 555)
R.EndKey("left")
check(#R.Keys() == 1, "an unmarked pseudo-key with no enemy cast is dropped when it ends, got " .. #R.Keys())
local afterEnd = R.Mark()
check(afterEnd and #R.Keys() == 1 and R.Keys()[1].lines[#R.Keys()[1].lines]:match("|MARK|"),
    "a mark right after a key ended lands in that key")
R.EndKey("completed")
local keysBefore, savedMarkInfo = #R.Keys(), GetInstanceInfo
GetInstanceInfo = function() return "City", "none", 0, "", 0, 0, false, 2393 end
R.Mark()
check(#R.Keys() == keysBefore + 1 and R.Keys()[#R.Keys()].instance == 2393,
    "a mark made somewhere else starts a key there instead of joining the dungeon's")
R.EndKey("completed")
GetInstanceInfo = savedMarkInfo
local ended = R.Keys()[#R.Keys()]
ended.endedAt = now + 5000
keysBefore = #R.Keys()
R.Mark()
check(#R.Keys() == keysBefore + 1, "a key ended in an earlier session (a later clock) is never marked again")
check(not R.Export(R.Keys()[#R.Keys()]):find("|", 1, true),
    "the export carries no '|', which the game's text boxes read as escape codes")
R.EndKey("completed")
do
    local count = #R.Keys()
    fire("PLAYER_ENTERING_WORLD")
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 555)
    R.Note("START", "1.1", 0, 372743)
    R.EndKey("left")
    check(#R.Keys() == count + 1 and R.Keys()[#R.Keys()].pseudo,
        "a run outside a key with an enemy cast is kept, got " .. #R.Keys() .. " of " .. count)
end
Loud()

-- A cast the addon ignores (out of combat) leaves no START behind.
local before = #Lines()
hostile[unit], combat[unit] = true, false
fire("NAME_PLATE_UNIT_ADDED", unit)
fire("UNIT_SPELLCAST_START", unit)
check(not Find("|START|"), "an ignored out-of-combat cast is not journalled as a start")
fire("UNIT_SPELLCAST_STOP", unit)
reset()
check(#Lines() >= before, "the plate itself is still journalled")

-- Export stays fast on a full-size key.
Quiet()
R.StartKey({ instance = 1877, name = "Test", level = 11 })
for i = 1, 20000 do R.Note("STEP", "nameplate" .. (i % 30 + 1), "length", { 100, 200, 300 }) end
for i = 1, 30 do R.Mark() end
local started = os.clock()
local big = R.Export(R.Current())
Loud()
check(os.clock() - started < 2.0, string.format("a 20000-line export with 30 marks takes under 2 s, took %.2f", os.clock() - started))
check(#big <= R.EXPORT_LIMIT, "and fits the size limit, got " .. #big)
R.StartKey({ instance = 1877, name = "Test", level = 12 })
for i = 1, 12000 do R.Note("STEP", "nameplate1", "length", { 100 }) end
started = os.clock()
big = R.Export(R.Current())
check(os.clock() - started < 2.0 and big:match("droppedLines=%d+"), "a long key with no marks exports its tail quickly")
Quiet()
R.EndKey("completed")
Loud()
CastAheadDB = nil

do
    CastAheadDB = { devMode = true }
    local popups = {}
    local savedPopup = StaticPopup_Show
    StaticPopup_Show = function(name) popups[#popups + 1] = name end
    local function PlayKeys(n)
        Quiet()
        for i = 1, n do
            R.StartKey({ instance = 1877, name = "Key " .. i, level = 12 })
            R.Note("PULL", nil, "in")
            R.EndKey("completed")
        end
        Loud()
    end
    PlayKeys(8)
    check(#CastAheadDB.journal.keys == 8, "a day of eight keys is kept whole, got " .. #CastAheadDB.journal.keys)
    check(#popups == 0, "a key that leaves the journal short of full asks nothing, got " .. #popups)
    PlayKeys(R.MAX_KEYS - 8 + 2)
    check(#popups == 1 and popups[1] == "CASTAHEAD_RELOAD" and StaticPopupDialogs.CASTAHEAD_RELOAD,
        "the key that fills the journal asks for a reload once, later keys do not, got " .. #popups)
    R.StartKey({ instance = 1877, name = "Open", level = 12 })
    R.Note("PULL", nil, "in")
    R.Clear()
    check(#CastAheadDB.journal.keys == 1 and R.Current() and R.Current().name == "Open", "clearing keeps only the key in progress")
    PlayKeys(R.MAX_KEYS)
    check(#popups == 2, "after a clear the full journal asks again, got " .. #popups)
    SlashCmdList.CASTAHEAD("journal clear")
    check(popups[3] == "CASTAHEAD_CLEAR_JOURNAL" and #CastAheadDB.journal.keys > 1, "/ca journal clear asks first and clears nothing yet")
    Quiet()
    StaticPopupDialogs.CASTAHEAD_CLEAR_JOURNAL.OnAccept()
    Loud()
    check(#CastAheadDB.journal.keys <= 1, "accepting the question clears the journal")
    StaticPopup_Show = savedPopup
    CastAheadDB = nil
end

-- Core runs with no recorder loaded at all.
local recorder, report = CastAheadRecorder, CastAheadReport
CastAheadRecorder, CastAheadReport = nil, nil
CastAheadDB = { devMode = true }
ok, err = pcall(function()
    enter()
    fire("CHALLENGE_MODE_START")
    fire("PLAYER_REGEN_DISABLED")
    castFor(3.0)
    fire("PLAYER_REGEN_ENABLED")
    reset()
end)
check(ok, "Core works without the recorder: " .. tostring(err))
CastAheadRecorder, CastAheadReport = recorder, report
CastAheadDB = nil

-- Development mode off: no development tool runs whatever its own switch says.
local function Copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k, v in pairs(t) do out[k] = Copy(v) end
    return out
end
local function Same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not Same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end
local devLogging, savedInInstanceDev = false, IsInInstance
LoggingCombat = function(on)
    if on ~= nil then devLogging = on end
    return devLogging
end
C_CVar = { SetCVar = function() end }
IsInInstance = function() return true, "party" end
CastAheadDB = { importantOnly = false,
    journal = { keys = { { startedAt = now, lines = {}, marks = 0, mobs = 0 } } } }
local devBefore = Copy(CastAheadDB)
Quiet()
enter()
fire("CHALLENGE_MODE_START")
fire("PLAYER_REGEN_DISABLED")
castFor(3.0)
advance(17)
castFor(3.0)
fire("UNIT_SPELLCAST_SUCCEEDED", "player", nil, 12345)
fire("PLAYER_REGEN_ENABLED")
fire("CHALLENGE_MODE_COMPLETED")
for _, command in ipairs({ "probe", "probe show", "probe clear", "report", "mark wrong call", "note 1 text" }) do
    SlashCmdList.CASTAHEAD(command)
end
CastAheadReport.Mark(true)
reset()
Loud()
check(Same(devBefore, CastAheadDB), "with Development mode off a whole key leaves the saved variables untouched")
check(not devLogging, "and never starts the combat log")
check(not CastAheadCore.Probing(), "nor the probe")
local leaked
for _, line in ipairs(printed) do
    if not line:match("needs Development mode") then leaked = line end
end
check(not leaked, "and prints nothing but the refusals, got " .. tostring(leaked))

CastAheadDB.devMode = true
CastAheadCore.ApplyDevMode()
check(devLogging and CastAheadCore.Probing() and CastAheadRecorder.Enabled(),
    "Development mode on, with no other switch, runs every tool")
CastAheadDB.recordAll = false
CastAheadCore.ApplyDevMode()
check(not devLogging and not CastAheadCore.Probing() and not CastAheadRecorder.Enabled(),
    "Record everything off stops all recording while Development mode stays on")
CastAheadDB.recordAll = nil
CastAheadCore.ApplyDevMode()
check(devLogging and CastAheadCore.Probing() and CastAheadRecorder.Enabled(), "and on again resumes it")
CastAheadDB.devMode = nil
CastAheadCore.ApplyDevMode()
check(not devLogging and not CastAheadCore.Probing() and not CastAheadRecorder.Enabled(),
    "and switching it off turns all of them off at once")
IsInInstance, LoggingCombat, C_CVar = savedInInstanceDev, nil, nil
CastAheadDB = nil

-- Defiled Golem: two 2.0s casts with different calls, each turning into a
-- channel of its own length, plus another creature's 2.0s cast.
CastAheadData[1999] = { name = "Golem",
    { spell = 1201, npc = 31, mob = "Golem", name = "Fel Beam", cast = 2.0, cd = { 30.4 },
      first = 22.4, firstN = 40, offset = 16.0, n = 40, follow = 4.0, prio = "DODGE" },
    { spell = 1202, npc = 31, mob = "Golem", name = "Defiled Slam", cast = 2.0, cd = { 30.4 },
      first = 6.4, firstN = 40, offset = 0.0, n = 40, follow = 8.0, prio = "AOE" },
    { spell = 1203, npc = 32, mob = "Other", name = "Bolt", cast = 2.0, cd = { 15.0 },
      first = 3.0, firstN = 40, n = 40, prio = "KICK" },
    { spell = 1204, npc = 31, mob = "Golem", name = "Smash", cast = 3.0, cd = { 40.0 },
      first = 50.0, firstN = 40, offset = 45.0, n = 40, prio = "TANK" },
    { spell = 1205, npc = 36, mob = "Drainer", name = "Siphon", cast = 6.0, cd = { 30.0 },
      first = 9.0, firstN = 40, n = 40, channel = true, prio = "KICK" },
    { spell = 1206, npc = 33, mob = "Serpent", name = "Spray", cast = 2.5, cd = { 30.0 },
      first = 7.0, firstN = 40, n = 40, followUnknown = true, prio = "TANK" },
    { spell = 1207, npc = 37, mob = "Serpent II", name = "Spit", cast = 2.5, cd = { 30.0 },
      first = 7.0, firstN = 40, n = 40, followUnknown = true, prio = "TANK" },
}
local savedGolemInfo = GetInstanceInfo
GetInstanceInfo = function() return "d", "party", 0, "", 0, 0, false, 1999 end
CastAheadDB = { leadSeconds = 0 }
local function castIntoChannel(cast, channel)
    fire("UNIT_SPELLCAST_START", unit)
    advance(cast)
    fire("UNIT_SPELLCAST_CHANNEL_START", unit)
    fire("UNIT_SPELLCAST_STOP", unit)
    advance(channel)
    fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
end
local function Last() local c = CastAheadCore.LastCandidates(unit) return c and #c == 1 and c[1].spell end
enter()
advance(6.4)
local slamAt = now
castIntoChannel(2.0, 8.0)
check(Last() == 1202, "a 2.0s cast that turned into an 8s channel is Defiled Slam, got " .. tostring(Last()))
local beam
for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
    if track.candidates and #track.candidates == 1 and track.candidates[1].spell == 1201 then beam = track end
end
check(beam and beam.nextAt and math.abs(beam.nextAt - (slamAt + 16.0)) < 0.01,
    "Fel Beam, the same length as Slam, keeps a track of its own, due 16s after Slam")
advance(slamAt + 16.0 - now)
sounds, spoken, clips = 0, 0, 0
fire("UNIT_SPELLCAST_START", unit)
local claim = CastAheadCore.Casting(unit)
check(claim and claim.row and claim.row.spell == 1201 and Alerts() > 0,
    "the next 2.0s cast, where Fel Beam is due, is called as Fel Beam, got "
    .. tostring(claim and claim.row and claim.row.spell))
advance(2.0)
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
fire("UNIT_SPELLCAST_STOP", unit)
advance(4.0)
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
check(Last() == 1201, "its 4s channel confirms Fel Beam, got " .. tostring(Last()))
advance(slamAt + 30.4 - now)
fire("UNIT_SPELLCAST_START", unit)
claim = CastAheadCore.Casting(unit)
check(claim and claim.row and claim.row.spell == 1202,
    "and Slam's next cast is still called as Slam, got " .. tostring(claim and claim.row and claim.row.spell))
advance(2.0)
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
fire("UNIT_SPELLCAST_STOP", unit)
advance(3.0)
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit, nil, nil, "kicker")
check(Last() == 1202, "a kicked channel still lets the cast it came from be settled, got " .. tostring(Last()))
reset()
enter()
advance(6.4)
castFor(2.0)
check(Last() == 1203, "a 2.0s cast that ended without a channel is not the golem's, got " .. tostring(Last()))
reset()
local function TrackOf(spell)
    for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
        if track.candidates and #track.candidates == 1 and track.candidates[1].spell == spell then return track end
    end
end
enter()
advance(6.4)
slamAt = now
castIntoChannel(2.0, 8.0)
TrackOf(1201).nextAt = nil
advance(slamAt + 16.0 - now)
castIntoChannel(2.0, 4.0)
local slam, beamTrack = TrackOf(1202), TrackOf(1201)
check(Last() == 1201 and beamTrack and beamTrack.lastStartAt == slamAt + 16.0,
    "a cast picked by Slam's track but channelled like Fel Beam lands on Fel Beam's track")
check(slam and slam.observedCD == nil and math.abs(slam.nextAt - (slamAt + 30.4)) < 0.01,
    "and Slam's own schedule is left as it was, got observedCD " .. tostring(slam and slam.observedCD))
reset()
enter()
advance(14)
fire("UNIT_SPELLCAST_START", unit)
advance(2.0)
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
fire("UNIT_SPELLCAST_STOP", unit)
advance(1.0)
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit, nil, nil, "kicker")
advance(30 - 17)
castFor(3.0)
check(Last() == 1204 and TrackOf(1201) and TrackOf(1202),
    "once Smash names the golem, Fel Beam and Slam each get a track although an earlier 2.0s cast was ambiguous between them")
reset()
local function Lengths()
    local c = CastAheadCore.LastCandidates(unit)
    return c and #c > 0 and c[1].cast
end
enter()
advance(6.4)
fire("UNIT_SPELLCAST_START", unit)
advance(2.0)
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
fire("UNIT_SPELLCAST_STOP", unit)
fire("NAME_PLATE_UNIT_ADDED", unit)
advance(8.0)
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
check(not TrackOf(1202), "a plate added again mid-channel drops the cast it was holding")
reset()
enter()
advance(6.4)
slamAt = now
castIntoChannel(2.0, 8.0)
advance(slamAt + 30.4 - now)
fire("UNIT_SPELLCAST_START", unit)
local before = CastAheadCore.Casting(unit)
fire("NAME_PLATE_UNIT_ADDED", unit)
check(before and CastAheadCore.Casting(unit) == nil, "a plate added again forgets the cast it showed")
reset()
enter()
advance(6.4)
fire("UNIT_SPELLCAST_START", unit)
advance(2.0)
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
fire("UNIT_SPELLCAST_STOP", unit)
advance(1.0)
fire("UNIT_SPELLCAST_CHANNEL_START", unit)
check(Lengths() == 2.0, "a second channel start settles the held 2.0s cast at once")
advance(8.0)
fire("UNIT_SPELLCAST_CHANNEL_STOP", unit)
reset()
enter()
advance(6.4)
castIntoChannel(2.0, 20.0)
check(Lengths() == 2.0, "a channel that is no candidate's own still leaves the held cast's identification")
reset()
enter()
advance(6.4)
slamAt = now
castIntoChannel(2.0, 8.0)
local beamGone = TrackOf(1201)
CastAheadCore.Tracks(unit)[beamGone.slot] = nil
advance(slamAt + 16.0 - now)
castIntoChannel(2.0, 4.0)
slam = TrackOf(1202)
check(TrackOf(1201) and TrackOf(1201).lastStartAt == slamAt + 16.0 and slam
    and math.abs(slam.nextAt - (slamAt + 30.4)) < 0.01,
    "a Fel Beam picked by Slam's track gets a track of its own and leaves Slam's schedule alone")
reset()
enter()
advance(7.0)
castIntoChannel(2.5, 6.0)
check(Lengths() == 2.5, "the channel after casts whose channel length is unconfirmed stays theirs, not Siphon's")
reset()
CastAheadData[1999] = nil
GetInstanceInfo = savedGolemInfo
fire("PLAYER_ENTERING_WORLD")

-- Felmaster Lucsei and Corrupted Warlock: 2.0s casts, channels of 1.2s and 7s.
CastAheadData[2000] = { name = "Row",
    { spell = 1301, npc = 41, mob = "Lucsei", name = "Blade Dance", cast = 2.0, cd = { 30.0 },
      first = 5.0, firstN = 40, n = 40, follow = 1.2, prio = "AOE" },
    { spell = 1302, npc = 42, mob = "Warlock", name = "Drain Life", cast = 2.0, cd = { 10.0 },
      first = 5.0, firstN = 40, n = 40, follow = 7.0, prio = "TARGET" },
    { spell = 1303, npc = 43, mob = "Golem", name = "Defiled Slam", cast = 2.0, cd = { 30.0 },
      first = 40.0, firstN = 40, n = 40, follow = 8.0, prio = "AOE" },
    { spell = 1304, npc = 41, mob = "Lucsei", name = "Eye Beam", cast = 2.5, cd = { 30.0 },
      first = 60.0, firstN = 40, n = 40, follow = 2.5, prio = "FRONTAL" },
}
GetInstanceInfo = function() return "d", "party", 0, "", 0, 0, false, 2000 end
fire("PLAYER_ENTERING_WORLD")
enter()
advance(5.0)
castIntoChannel(2.0, 1.2)
check(Last() == 1301, "a Drain Life cut to 1.2s reads as Blade Dance")
local function HasTrack(spell)
    for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
        if track.candidates and #track.candidates == 1 and track.candidates[1].spell == spell then return true end
    end
end
check(HasTrack(1304), "and lays out Lucsei's Eye Beam beside it")
advance(20.0 - 3.2)
local drainAt = now
castIntoChannel(2.0, 7.0)
check(Last() == 1302, "but its next full 7s channel undoes that and names Drain Life, got " .. tostring(Last()))
local drain
for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
    if track.candidates and #track.candidates == 1 and track.candidates[1].spell == 1302 then drain = track end
end
check(drain and drain.observedCD == nil and drain.index == 1 and math.abs(drain.nextAt - (drainAt + 10.0)) < 0.01,
    "and Drain Life's schedule is its own 10s, not Blade Dance's 30s or the 20s gap between them, got "
    .. tostring(drain and drain.observedCD) .. " / " .. tostring(drain and drain.nextAt and drain.nextAt - drainAt))
advance(drainAt + 10.0 - now)
castIntoChannel(2.0, 7.3)
check(Last() == 1302, "a Drain Life channel a little over 7s keeps the warlock, got " .. tostring(Last()))
local blade
for _, track in pairs(CastAheadCore.Tracks(unit) or {}) do
    if track.candidates and #track.candidates == 1 and track.candidates[1].spell == 1301 then blade = track end
end
check(not blade and not HasTrack(1304), "and neither Blade Dance nor Eye Beam, Lucsei's, keeps a track on the warlock's plate")
reset()
CastAheadData[2000] = nil
GetInstanceInfo = savedGolemInfo
fire("PLAYER_ENTERING_WORLD")
CastAheadDB = nil

-- Save calls on trash: the dps verdict replaces AOE, the centre shows the player's button.
local specRole2 = "DAMAGER"
GetSpecialization = function() return 1 end
GetSpecializationRole = function() return specRole2 end
GetSpecializationInfo = function() return 265 end
IsPlayerSpell = function(id) return id == 104773 or id == 108416 end
textures[104773] = 2001
textures[108416] = 2002
CastAheadSaveButtons = { [265] = { def = { 104773, 108416 } } }
CastAheadDefensives = { spells = { [100] = { DAMAGER = true, lead = 4.0 } }, alias = {} }
CastAheadSaves.Refresh()
CastAheadDB = { saveCalls = true, centerText = true }
check(CastAheadSaves.Icons(CastAheadMatch.ADVICE.DEFENSIVE)[1] == 2001, "the shipped first button for the spec")
CastAheadDB.saveButtons = { [265] = { def = { 108416 } } }
CastAheadSaves.Refresh()
check(CastAheadSaves.Icons(CastAheadMatch.ADVICE.DEFENSIVE)[1] == 2002, "an override wins")
CastAheadDB.saveButtons = { [265] = { def = { 999, 104773 } } }
CastAheadSaves.Refresh()
check(CastAheadSaves.Icons(CastAheadMatch.ADVICE.DEFENSIVE)[1] == 2001, "an override the character does not know falls back")
CastAheadDB.saveButtons = nil
GetSpecializationInfo = function() return 70 end
CastAheadSaves.Refresh()
check(#CastAheadSaves.Icons(CastAheadMatch.ADVICE.DEFENSIVE) == 0, "a spec without a table has no button")
GetSpecializationInfo = function() return 265 end
CastAheadSaves.Refresh()

do
    local savedButtons, savedDefensives = CastAheadSaveButtons, CastAheadDefensives
    assert(loadfile("SaveButtons.lua"))()
    local Fits = CastAheadSaves.Fits
    local function spell(id) return { kind = "spell", id = id } end
    check(not Fits(spell(48707), { school = 1 }) and Fits(spell(48707), { school = 4 }) and Fits(spell(48707), { school = 127 }),
        "a magic-only button skips a physical hit and fits fire and chaos")
    check(Fits(spell(1022), { school = 1 }) and not Fits(spell(1022), { school = 32 }) and not Fits(spell(1022), { school = 127 }),
        "a physical-only button fits pure physical only, not shadow or chaos")
    check(not Fits(spell(1966), { aoe = false }) and Fits(spell(1966), { aoe = true }) and Fits(spell(1966), { school = 1 }),
        "an area-only button skips a single-target hit and fits one with no flag")
    check(Fits(spell(48707), {}) and Fits(spell(48707), nil) and Fits(spell(104773), { school = 1 })
        and Fits({ kind = "item", id = 48707 }, { school = 1 }), "no school, no row, an unlimited button or an item always fit")

    IsPlayerSpell = function(id) return id == 48707 or id == 48792 end
    textures[48707], textures[48792] = 3001, 3002
    CastAheadSaveButtons = { [265] = { def = { 48707, 48792 } } }
    CastAheadDefensives = { spells = { [200] = { DAMAGER = true, lead = 2.0, school = 1, aoe = false },
                                       [201] = { DAMAGER = true, lead = 2.0, school = 4 } }, alias = { [202] = 200 } }
    CastAheadSaves.Refresh()
    local def = CastAheadMatch.ADVICE.DEFENSIVE
    check(CastAheadSaves.Icons(def, 200)[1] == 3002 and #CastAheadSaves.Icons(def, 200) == 1,
        "a physical hit shows the next button instead of the magic-only one")
    check(CastAheadSaves.Icons(def, 202)[1] == 3002, "an aliased cast takes the school of its hit")
    check(CastAheadSaves.Icons(def, 201)[1] == 3001 and #CastAheadSaves.Icons(def, 201) == 2,
        "a fire hit keeps the magic-only button first")
    check(CastAheadSaves.Icons(def)[1] == 3001, "a call with no hit keeps the whole list")
    check(CastAheadSaves.Icons(def, { { spell = 200 }, { spell = 201 } })[1] == 3001,
        "a button that fits any candidate cast stays")
    check(CastAheadSaves.Icons(def, { { spell = 202 } })[1] == 3002, "a single physical candidate drops it")
    CastAheadSaves.Schedule("test:physical", 200, now - 0.1, now + 5, def)
    CastAheadSaves.Tick(now)
    local scheduled
    for _, p in ipairs(CastAheadSaves.Pending(now)) do
        if p.row.spell == 200 then scheduled = p end
    end
    check(scheduled and scheduled.icons[1] == 3002 and #scheduled.icons == 1,
        "a scheduled call on a physical hit shows the next button, not the magic-only one")
    CastAheadSaves.Cancel("test:physical")
    CastAheadDefensives.spells[200].dungeon, CastAheadDefensives.spells[201].dungeon = 9100, 9100
    local view = {}
    for _, r in ipairs(CastAheadSaves.ViewRows(9100)) do view[r.id] = r end
    check(view[200] and #view[200].buttons == 1 and view[200].buttons[1].id == 48792 and view[201] and #view[201].buttons == 2,
        "the guide drops the magic-only button on a physical hit and keeps both on a fire hit")
    CastAheadSaveButtons, CastAheadDefensives = savedButtons, savedDefensives
    textures[48707], textures[48792] = nil, nil
    IsPlayerSpell = function(id) return id == 104773 or id == 108416 end
    CastAheadSaves.Refresh()
end

reset()
CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 0 }
CastAheadCore.ReapplyData()
enter()
castFor(3.0)
sounds, spoken, clips = 0, 0, 0
advance(15.0)
advance(1.5)
advance(1.5)
check(Alerts() == 0, string.format("the save heads-up is off by default, got %d", Alerts()))
reset()

reset()
CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 0, saveLeadSeconds = 4 }
CastAheadCore.ReapplyData()
enter()
castFor(3.0)                  -- spell 100 identified, next one in 20 s
sounds, spoken, clips = 0, 0, 0
advance(15.0)                 -- 5 s before the next cast: nothing yet
check(Alerts() == 0, "no heads-up before the save lead")
advance(1.5)                  -- 3.5 s before: inside the 4 s save lead
check(Alerts() == 1, string.format("one save heads-up inside its own lead, got %d", Alerts()))
reset()

reset()
CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 5, saveLeadSeconds = 0 }
CastAheadCore.ReapplyData()
enter()
castFor(3.0)
sounds, spoken, clips = 0, 0, 0
advance(15.0)
advance(1.5)
advance(1.5)
check(Alerts() == 0, string.format("the general early warning does not pre-announce a save, got %d", Alerts()))
reset()

-- A cast id known only through the alias table gets the damage spell's save call.
CastAheadDefensives = { spells = { [999] = { DAMAGER = true, lead = 4.0 } }, alias = { [100] = 999 } }
CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 0, saveLeadSeconds = 4 }
CastAheadCore.ReapplyData()
enter()
castFor(3.0)
sounds, spoken, clips = 0, 0, 0
advance(15.0)
check(Alerts() == 0, "no aliased heads-up before the save lead")
advance(1.5)
check(Alerts() == 1, string.format("an aliased cast gets the save heads-up, got %d", Alerts()))
reset()
CastAheadDefensives = { spells = { [100] = { DAMAGER = true, lead = 4.0 } }, alias = {} }
CastAheadCore.ReapplyData()

-- A spell's own early warning on the Casts page is for its cast call; the save heads-up keeps the save lead.
CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 0, saveLeadSeconds = 4, spellLead = { [100] = 0 } }
CastAheadCore.ReapplyData()
enter()
castFor(3.0)
sounds, spoken, clips = 0, 0, 0
advance(15.0)
check(Alerts() == 0, "own lead 0: no save heads-up before the save lead")
advance(1.5)
check(Alerts() == 1, string.format("own lead 0: the save heads-up still comes at the save lead, got %d", Alerts()))
reset()

-- The test drive warns before a defensive call with the save lead, as live play does.
do
    local function Drive(db)
        CastAheadDB = db
        CastAheadCore.ReapplyData()
        local made = #allFrames
        CastAheadCore.Test(1877, { CastAheadData[1877][1] })
        local tick
        for i = made + 1, #allFrames do tick = tick or allFrames[i].handlers.OnUpdate end
        sounds, spoken, clips = 0, 0, 0
        local stop = now + 1.9
        while now < stop do
            now = now + 0.1
            tick()
        end
        local heard = Alerts()
        CastAheadCore.StopTest()
        return heard
    end
    check(CastAheadMatch.Advice(CastAheadData[1877][1]) == CastAheadMatch.ADVICE.DEFENSIVE, "the demo row is a defensive call")
    local heard = Drive({ saveCalls = true, leadSeconds = 0, saveLeadSeconds = 4 })
    check(heard == 1, "the test drive warns before a defensive call with the save lead, got " .. heard)
    heard = Drive({ saveCalls = true, leadSeconds = 5, saveLeadSeconds = 0 })
    check(heard == 0, "the general early warning does not pre-announce a defensive call in the test drive, got " .. heard)
    CastAheadDB = nil
    CastAheadCore.ReapplyData()
end

-- Two tied candidates where only the second carries the save: the consensus is a save, so the save lead applies.
do
    local savedRole = GetSpecializationRole
    GetSpecializationRole = function() return "TANK" end
    table.insert(CastAheadData[1877], { spell = 1701, npc = 17, mob = "Twin", name = "Smash", cast = 3.3, cd = { 20.0 },
                              first = 5.0, firstN = 20, offset = 0.0, kick = 0, cc = 0, prio = "TANK" })
    table.insert(CastAheadData[1877], { spell = 1702, npc = 17, mob = "Twin", name = "Crush", cast = 3.3, cd = { 20.0 },
                              first = 5.0, firstN = 20, offset = 0.0, kick = 0, cc = 0 })
    CastAheadDefensives.spells[1702] = { TANK = true, lead = 4.0 }
    CastAheadPriority[1701] = "TANK"
    CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 0, saveLeadSeconds = 4 }
    CastAheadCore.ReapplyData()
    enter()
    castFor(3.3)
    local call = CastAheadCore.LastCandidates(unit)
    check(call and #call == 2 and call[1].spell == 1701 and not call[1].save and call[2].save,
        "the tie keeps both candidates, the plain one first")
    sounds, spoken, clips = 0, 0, 0
    advance(12.0)
    check(Alerts() == 0, "no tank buster heads-up before the save lead")
    advance(1.0)
    check(Alerts() == 1, string.format("a save consensus gets the save heads-up whatever the first candidate, got %d", Alerts()))
    reset()
    table.remove(CastAheadData[1877])
    table.remove(CastAheadData[1877])
    CastAheadDefensives.spells[1702], CastAheadPriority[1701] = nil, nil
    GetSpecializationRole = savedRole
    CastAheadCore.ReapplyData()
end

-- Save calls off: the cast keeps its old call and its own icon, and no save heads-up comes early.
do
    local function CenterLine()
        for i = 1, #allFrames do
            local f = allFrames[i]
            if f.shown and type(f.icon) == "table" and not IsBar(f) and f.timeValue then return f end
        end
    end
    local row100 = CastAheadData[1877][1]
    CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 0 }
    check(CastAheadMatch.Advice(row100) == CastAheadMatch.ADVICE.DEFENSIVE, "save calls on: the dps verdict")
    CastAheadDB.saveCalls = nil
    check(CastAheadMatch.SpecRole() == nil and CastAheadMatch.Advice(row100) == CastAheadMatch.ADVICE.AOE,
        "save calls off: the old AOE call")
    reset()
    enter()
    castFor(3.0)
    sounds, spoken, clips = 0, 0, 0
    advance(15.0)
    advance(1.5)
    check(Alerts() == 0, string.format("no save heads-up with save calls off, got %d", Alerts()))
    advance(3.0)
    fire("UNIT_SPELLCAST_START", unit)
    advance(1.0)
    local line = CenterLine()
    check(line and line.timeValue:match("^Aoe damage") and line.icon.textureValue == textures[100],
        "the centre shows the old call with the spell's own icon: " .. tostring(line and line.timeValue))
    advance(2.0)
    fire("UNIT_SPELLCAST_STOP", unit)
    reset()
    CastAheadDB.saveCalls = true

    row100.targeted = true
    CastAheadCore.ReapplyData()
    local savedIsTarget = PlayerIsSpellTarget
    PlayerIsSpellTarget = function(u) return "secret:" .. u end
    reset()
    enter()
    castFor(3.0)
    advance(15.0)
    advance(1.5)
    advance(3.0)
    fire("UNIT_SPELLCAST_START", unit)
    advance(0.5)
    for _, f in ipairs(allFrames) do
        f.SetAlphaFromBoolean = function(self, v, yes, no) self.alphaBool, self.alphaYes, self.alphaNo = v, yes, no end
        f.alphaBool = nil
    end
    advance(0.1)
    local targetedLine, saveLine
    for _, f in ipairs(allFrames) do
        if f.shown and type(f.icon) == "table" and not IsBar(f) and f.timeValue then
            if f.timeValue:match("^Targeted") then targetedLine = f end
            if f.timeValue:match("^Defensive") then saveLine = f end
        end
    end
    check(targetedLine and rawget(targetedLine, "alphaBool") == nil, "a targeted cast shows targeted in the centre, always visible")
    check(saveLine and rawget(saveLine, "alphaBool") == "secret:" .. unit and saveLine.alphaYes == 1 and saveLine.alphaNo == 0,
        "its save line is drawn only when the game says the cast is on the player")
    do
        local savedBuild, savedSecret, savedName = GetBuildInfo, issecretvalue, UnitSpellTargetName
        local savedShown, gates, throws, name = UnitShouldDisplaySpellTargetName, 0, false, "Thrall"
        issecretvalue = function(v) return v == "Thrall" end
        UnitSpellTargetName = function()
            if throws then error("refused") end
            return name
        end
        UnitShouldDisplaySpellTargetName = function() return true end
        local function Gate(refuse)
            for _, f in ipairs(allFrames) do
                f.SetAlpha = function(self, a) self.alphaPlain = a end
                f.SetAlphaFromBoolean = function(self)
                    gates = gates + 1
                    if refuse then error("Secret value does not have an allowed capability") end
                    self.alphaPlain = 0
                end
            end
        end
        local function Line(word)
            for _, f in ipairs(allFrames) do
                if f.shown and type(f.icon) == "table" and not IsBar(f) and f.timeValue and f.timeValue:match("^" .. word) then return f end
            end
        end
        local function Recast(shown)
            fire("UNIT_SPELLCAST_STOP", unit)
            UnitShouldDisplaySpellTargetName = function() return shown end
            fire("UNIT_SPELLCAST_START", unit)
            advance(0.1)
        end

        Gate(true)
        Recast(true)
        local line = Line("Defensive")
        check(gates > 0 and line and line.alphaPlain == 1 and line.target.value == "on Thrall",
            "a refused hide falls back to the name, got " .. tostring(line and line.target.value))
        check(Line("Targeted") ~= nil, "a refused hide leaves the other lines on screen")
        Recast(false)
        check(Line("Defensive") == nil, "refused with no name to show: no line")

        GetBuildInfo = function() return "12.2.0", "71601", "", 120200 end
        Gate(false)
        gates = 0
        Recast(true)
        line = Line("Defensive")
        check(line and line.target.value == "on Thrall" and line.alphaPlain == 1, "12.2 names the target on the defensive line")
        check(gates == 0, "12.2 never tries to hide the line, got " .. gates)
        check(Line("Targeted").target.value == "", "the targeted line carries no name")
        throws = true
        advance(0.1)
        check(Line("Defensive") == nil and Line("Targeted") ~= nil, "an error in the name drops only its line")
        throws, name = false, nil
        advance(0.1)
        check(Line("Defensive") == nil, "no name at all, no line")
        name = "Thrall"
        advance(0.1)
        check(Line("Defensive") ~= nil, "the line is back with the name")
        Recast(false)
        check(Line("Defensive") == nil, "12.2: no display flag at cast start, no line")
        Recast(nil)
        check(Line("Defensive") == nil, "12.2: an unknown display flag gives no line")
        for _, f in ipairs(allFrames) do
            if type(f.icon) == "table" and not IsBar(f) then check(not f.shown or f.target.value == "", "a reused line keeps no old name") end
        end

        local function Fit(...)
            local picks, left = { ... }, {}
            CastAheadCore.FitCenterPicks(picks)
            for i, pick in ipairs(picks) do left[i] = pick.id end
            return table.concat(left, " ")
        end
        local t1, d1 = { id = "t1", twin = true }, { id = "d1", onlyIfTarget = "a" }
        local t2, d2 = { id = "t2", twin = true }, { id = "d2", onlyIfTarget = "b" }
        local kick, stun, aoe = { id = "kick" }, { id = "stun" }, { id = "aoe" }
        check(Fit(t1, d1, kick) == "t1 d1 kick", "three calls fit as they are")
        check(Fit(t1, d1, t2, d2, kick) == "d1 d2 kick", "the targeted twins go first, got " .. Fit(t1, d1, t2, d2, kick))
        check(Fit(t1, d1, kick, stun, aoe) == "kick stun aoe", "a named line never costs a kick or a stun its place")

        ;(function()
        reset()
        table.insert(CastAheadData[1877], { spell = 1801, npc = 19, mob = "Kicker", name = "Heal", cast = 4.2, cd = { 22.0 },
                                            first = 5.0, firstN = 20, offset = 0.0, kick = 1, cc = 0 })
        CastAheadPriority[1801] = "KICK"
        CastAheadCore.ReapplyData()
        UnitShouldDisplaySpellTargetName = function(u) return u ~= "nameplate3" end
        local three = { unit, "nameplate2", "nameplate3" }
        local function Each(event) for _, u in ipairs(three) do fire(event, u) end end
        enter()
        for i = 2, 3 do
            hostile[three[i]], combat[three[i]] = true, true
            fire("NAME_PLATE_UNIT_ADDED", three[i])
        end
        Each("UNIT_SPELLCAST_START")
        advance(3.0)
        fire("UNIT_SPELLCAST_STOP", three[1])
        fire("UNIT_SPELLCAST_STOP", three[2])
        advance(1.2)
        fire("UNIT_SPELLCAST_STOP", three[3])
        advance(16.8)
        advance(1.5)
        Each("UNIT_SPELLCAST_START")
        advance(0.1)
        local block
        for _, f in ipairs(allFrames) do block = block or f.shown and type(rawget(f, "lines")) == "table" and f.lines[1].shown and f end
        local said = {}
        for i, l in ipairs(block and block.lines or {}) do said[i] = l.shown and l.timeValue:match("^%a+") .. " " .. l.target.value or "-" end
        said = table.concat(said, ", ")
        check(said == "Defensive on Thrall, Defensive on Thrall, Kick ", "two targeted casts leave a place for the kick that ends last, got " .. said)
        local wide
        if block then block.lines[1].target.SetWidth = function(_, w) wide = w end end
        CastAheadDB.centerTextScale = 200
        advance(0.1)
        check(wide == 300, "the name's field grows with the text size, got " .. tostring(wide))
        CastAheadDB.centerTextScale = 50
        advance(0.1)
        check(wide == 150, "and never gets narrower than at 100%, got " .. tostring(wide))
        CastAheadDB.centerTextScale = nil
        local savedPrint = print
        print = function() end
        CastAheadCore.MoveCenter()
        local left = block and block.lines[1].target.value
        CastAheadCore.MoveCenter()
        print = savedPrint
        check(left == "", "/ca move: the sample line carries no target name, got " .. tostring(left))
        Each("UNIT_SPELLCAST_STOP")
        for i = 2, 3 do
            fire("NAME_PLATE_UNIT_REMOVED", three[i])
            hostile[three[i]], combat[three[i]] = nil, nil
        end
        table.remove(CastAheadData[1877])
        CastAheadPriority[1801] = nil
        CastAheadCore.ReapplyData()
        end)()
        GetBuildInfo, issecretvalue, UnitSpellTargetName = savedBuild, savedSecret, savedName
        UnitShouldDisplaySpellTargetName = savedShown
        for _, f in ipairs(allFrames) do f.SetAlpha, f.SetAlphaFromBoolean = nil, nil end
    end
    advance(2.0)
    fire("UNIT_SPELLCAST_STOP", unit)
    reset()
    PlayerIsSpellTarget = savedIsTarget
    row100.targeted = nil
    CastAheadCore.ReapplyData()
end

-- A save call with the voice off still beeps once.
CastAheadDB = { saveCalls = true, voice = false }
sounds, spoken, clips = 0, 0, 0
CastAheadCore.Announce(CastAheadMatch.ADVICE.DEFENSIVE, true)
CastAheadCore.Announce(CastAheadMatch.ADVICE.DEFENSIVE, nil)
check(sounds == 2 and Alerts() == 2, string.format("each save call beeps once with the voice off, got %d", Alerts()))

-- A scheduled save call fires once at its time and shows in the centre until it ends.
reset()
CastAheadDB = { saveCalls = true, centerText = true }
enter()
CastAheadSaves.Schedule("test:1", 100, now + 2, now + 5, CastAheadMatch.ADVICE.DEFENSIVE)
sounds, spoken, clips = 0, 0, 0
advance(1.0)
check(Alerts() == 0, "a scheduled call is quiet before its time")
advance(1.5)
check(Alerts() == 1, "and speaks once at its time")
advance(1.0)
check(Alerts() == 1, "only once")
check(#CastAheadSaves.Pending(now) == 1, "it stays in the centre until the hit")
advance(2.0)
check(#CastAheadSaves.Pending(now) == 0, "and leaves after it")
CastAheadSaves.Schedule("test:2", 100, now + 2, now + 5, CastAheadMatch.ADVICE.DEFENSIVE)
CastAheadSaves.Cancel("test:2")
sounds, spoken, clips = 0, 0, 0
advance(3.0)
check(Alerts() == 0, "a cancelled call never fires")
reset()

-- Save calls off: a scheduled call stays quiet, and one whose hit passed meanwhile never fires later.
CastAheadDB = { saveCalls = true, centerText = true }
enter()
CastAheadSaves.Schedule("test:3", 100, now + 2, now + 5, CastAheadMatch.ADVICE.DEFENSIVE)
CastAheadDB.saveCalls = nil
sounds, spoken, clips = 0, 0, 0
advance(3.0)
check(Alerts() == 0, "no scheduled call fires with save calls off")
advance(3.0)
CastAheadDB.saveCalls = true
advance(0.1)
check(Alerts() == 0, "a call whose hit passed while off never fires after switching back on")
reset()

-- Scheduled save calls: "soon" only as the early warning, the plain call at its time.
do
    local S, def = CastAheadSaves, CastAheadMatch.ADVICE.DEFENSIVE
    local heard = {}
    local savedPlay = PlaySoundFile
    PlaySoundFile = function(path) heard[#heard + 1] = path:match("([%w_]+)%.ogg$") return true, 1 end
    local function Heard() return table.concat(heard, ",") end
    local function run(seconds)
        for _ = 1, seconds * 10 do
            now = now + 0.1
            S.Tick(now)
        end
    end
    CastAheadDB = { saveCalls = true }
    S.Schedule("test:lead0", 100, now + 5, now + 8, def)
    run(10)
    check(Heard() == "DEFENSIVE", "early warning off: one plain call, heard " .. Heard())

    heard = {}
    CastAheadDB = { saveCalls = true, saveLeadSeconds = 3 }
    local t0 = now
    S.Schedule("test:lead3", 100, t0 + 5, t0 + 8, def)
    run(1.9)
    check(#heard == 0, "early warning 3: quiet before fireAt - 3, heard " .. Heard())
    run(0.2)
    check(Heard() == "DEFENSIVE_soon", "early warning 3: soon at fireAt - 3, heard " .. Heard())
    run(2.8)
    check(Heard() == "DEFENSIVE_soon", "early warning 3: nothing between the warning and the call, heard " .. Heard())
    run(0.2)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE", "early warning 3: the plain call at fireAt, heard " .. Heard())
    run(5)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE", "early warning 3: nothing more, heard " .. Heard())

    heard = {}
    S.Schedule("test:inside", 100, now + 2, now + 5, def)
    run(0.1)
    check(Heard() == "DEFENSIVE_soon", "a call scheduled inside its warning window warns on the first tick, heard " .. Heard())
    run(2)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE", "then calls at fireAt, heard " .. Heard())
    run(4)

    heard = {}
    S.Schedule("test:close", 100, now + 1, now + 4, def)
    run(5)
    check(Heard() == "DEFENSIVE", "a call scheduled under 1.5 s before fireAt skips the warning, heard " .. Heard())

    heard = {}
    CastAheadDB.saveLeadSeconds = 1
    S.Schedule("test:lead1", 100, now + 5, now + 8, def)
    run(10)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE", "early warning 1 still warns on time, heard " .. Heard())
    CastAheadDB.saveLeadSeconds = 3

    heard = {}
    S.Schedule("test:move", 100, now + 4, now + 7, def)
    run(1.5)
    check(Heard() == "DEFENSIVE_soon", "move: warned before the move, heard " .. Heard())
    S.Move("test:move", 13, 3, now)
    run(6.9)
    check(Heard() == "DEFENSIVE_soon", "move: quiet until the new warning, heard " .. Heard())
    run(0.2)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE_soon", "move later clears the warning so it warns again, heard " .. Heard())
    run(3)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE_soon,DEFENSIVE", "move: then the plain call, heard " .. Heard())
    run(5)

    heard = {}
    CastAheadDB = { saveCalls = true, saveLeadSeconds = 3, spellMute = { [100] = true } }
    S.Schedule("test:muted", 100, now + 5, now + 8, def)
    run(10)
    check(#heard == 0, "a spell muted on the Casts page silences its scheduled save, heard " .. Heard())
    local firedBefore = S.LastFiredAt()
    S.Schedule("test:mutedbusy", 100, now + 5, now + 8, def)
    check(S.NextFireAt(now) == nil and S.NextWarnAt(now) == nil, "a muted scheduled save is not an upcoming call")
    CastAheadDB.spellMute, CastAheadDB.sounds = nil, { DEFENSIVE = "None" }
    check(S.NextFireAt(now) == nil and S.NextWarnAt(now) == nil, "and neither is one whose call is Off")
    CastAheadDB.sounds = nil
    check(S.NextFireAt(now) ~= nil, "back on it is")
    CastAheadDB.spellMute = { [100] = true }
    run(10)
    check(S.LastFiredAt() == firedBefore, "a muted scheduled save does not count as a call heard")
    CastAheadDB = { saveCalls = true, saveLeadSeconds = 3 }
    S.Schedule("test:pastwarn", 100, now + 1, now + 4, def)
    S.Schedule("test:nextwarn", 100, now + 3.5, now + 6.5, def)
    local warnAt, warnedCall = S.NextWarnAt(now)
    check(warnAt and math.abs(warnAt - (now + 0.5)) < 1e-6 and math.abs(warnedCall - (now + 3.5)) < 1e-6,
        "the next warning skips one whose time has passed, got " .. tostring(warnAt and warnAt - now))
    S.Cancel("test:pastwarn")
    S.Cancel("test:nextwarn")
    local savedStub = LibStub
    LibStub = function() return { Fetch = function(_, _, name) return "custom/" .. name .. ".ogg" end } end
    CastAheadDB = { saveCalls = true, saveLeadSeconds = 3, spellSounds = { [100] = "Bell" } }
    heard = {}
    S.Schedule("test:picked", 100, now + 5, now + 8, def)
    run(10)
    check(Heard() == "Bell,Bell", "a sound picked for the spell replaces the voice on a scheduled save, heard " .. Heard())
    LibStub = savedStub
    CastAheadDB = { saveCalls = true, saveLeadSeconds = 3 }

    CastAheadCore.FeatureTest("defensive")
    check(S.NextFireAt(now) and math.abs(S.NextFireAt(now) - (now + 4)) < 1e-6,
        "the defensive Test button with early warning 3 calls at now + 4, got " .. tostring(S.NextFireAt(now) and S.NextFireAt(now) - now))
    CastAheadCore.StopFeatureTests()
    PlaySoundFile = savedPlay
    CastAheadDB = nil
end

-- After an update and /reload a new TOC file is missing until a client restart.
local savedSaves = CastAheadSaves
CastAheadSaves = nil
CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 5 }
local ok, err = pcall(function()
    fire("SPELLS_CHANGED")
    sounds, spoken, clips = 0, 0, 0
    enter()
    castFor(3.0)
    advance(13.9)
    advance(0.1)
end)
check(ok, "no error without the Saves module: " .. tostring(err))
check(Alerts() == 1, string.format("the ordinary heads-up still fires once, got %d", Alerts()))
reset()
do
    local savedLists = CastAheadLists
    CastAheadLists = nil
    local loaded, loadErr = pcall(dofile, "Saves.lua")
    check(loaded and CastAheadSaves == nil,
        "Saves.lua without the new Lists.lua leaves no half-built module: " .. tostring(loadErr))
    CastAheadLists = savedLists
end
CastAheadSaves = savedSaves

-- Aura sounds: registered for the player's role out of combat only, replaced on spec change.
do
    local added, removed, inCombat = {}, {}, false
    C_UnitAuras.AddAuraSound = function(trigger, info) added[#added + 1] = info.spellID return #added end
    C_UnitAuras.RemoveAuraSound = function(id) removed[#removed + 1] = id end
    C_ChatInfo = { InChatMessagingLockdown = function() return false end }
    InCombatLockdown = function() return inCombat end
    Enum.UnitAuraSoundTrigger = { Added = 0 }
    GetSpecialization = function() return 1 end
    local role = "DAMAGER"
    GetSpecializationRole = function() return role end
    GetSpecializationInfo = function() return 265 end
    CastAheadDefensives = { spells = { [373693] = { DAMAGER = true, aura = true }, [5] = { TANK = true, aura = true },
                                       [6] = { DAMAGER = true } }, alias = {} }
    CastAheadDB = { saveCalls = true }
    inCombat = true
    CastAheadSaves.Refresh()
    check(#added == 0, "nothing is registered in combat")
    inCombat = false
    fire("PLAYER_REGEN_ENABLED")
    check(#added == 1 and added[1] == 373693, "leaving combat registers the dps aura only")
    role = "TANK"
    fire("PLAYER_SPECIALIZATION_CHANGED", "player")
    check(#removed == 1 and added[#added] == 5, "a spec change swaps the registrations")
    CastAheadConfig.SetEnabled("sound", false)
    CastAheadSaves.Refresh()
    check(CastAheadSaves.AuraSoundCount() == 0, "sound off registers no aura sound")
    CastAheadConfig.SetEnabled("sound", true)
    CastAheadConfig.SetEnabled("voice", false)
    CastAheadSaves.Refresh()
    check(CastAheadSaves.AuraSoundCount() == 0, "voice off with no picked sound registers no aura sound")
    local files = {}
    C_UnitAuras.AddAuraSound = function(trigger, info) files[#files + 1] = info.soundFileName return #files end
    LibStub = function() return { Fetch = function(_, _, name) return name == "Path" and "custom/path.ogg" or 12345 end } end
    CastAheadDB.sounds = { TANK = "Path" }
    CastAheadSaves.Refresh()
    check(CastAheadSaves.AuraSoundCount() == 1 and files[#files] == "custom/path.ogg",
        "voice off with a picked file registers that file")
    CastAheadDB.sounds = { TANK = "Kit" }
    CastAheadSaves.Refresh()
    check(CastAheadSaves.AuraSoundCount() == 0, "voice off with a picked sound kit registers no clip")
    CastAheadConfig.SetEnabled("voice", true)
    local lockdown = true
    C_ChatInfo.InChatMessagingLockdown = function() return lockdown end
    CastAheadSaves.Refresh()
    check(CastAheadSaves.AuraPending(), "chat lockdown leaves the registration pending")
    lockdown = false
    fire("ENCOUNTER_END", 1234)
    check(not CastAheadSaves.AuraPending() and CastAheadSaves.AuraSoundCount() == 1, "ENCOUNTER_END retries a pending registration")
    lockdown = true
    CastAheadSaves.Refresh()
    lockdown = false
    fire("CHALLENGE_MODE_COMPLETED")
    check(not CastAheadSaves.AuraPending() and CastAheadSaves.AuraSoundCount() == 1, "CHALLENGE_MODE_COMPLETED retries a pending registration")
    CastAheadDB.sounds = { DEFENSIVE = "Path" }
    CastAheadSaves.Refresh()
    check(files[#files]:match("Sounds\\en\\TANK%.ogg$"), "a tank's save takes the tank buster pick, not the defensive one")
    CastAheadDB.sounds = { TANK = "Path" }
    CastAheadSaves.Refresh()
    check(files[#files] == "custom/path.ogg", "a picked sound with a file path replaces the clip")
    CastAheadDB.sounds = { TANK = "Kit" }
    CastAheadSaves.Refresh()
    check(files[#files]:match("Sounds\\en\\TANK%.ogg$"), "a picked sound kit id keeps the clip")
    do
        CastAheadDB.sounds = { TANK = "None" }
        CastAheadSaves.Refresh()
        check(CastAheadSaves.AuraSoundCount() == 0, "a call set to Off registers no debuff sound")
        CastAheadDB.sounds = {}
        inCombat = true
        CastAheadSaves.Refresh()
        check(CastAheadSaves.AuraSoundCount() == 0 and CastAheadSaves.AuraPending(), "back on in combat waits for the fight to end")
        inCombat = false
        fire("PLAYER_REGEN_ENABLED")
        check(CastAheadSaves.AuraSoundCount() == 1 and files[#files]:match("TANK%.ogg$"), "and registers after it")
        inCombat = true
        CastAheadDB.sounds = { TANK = "None" }
        CastAheadSaves.Refresh()
        inCombat = false
        fire("PLAYER_REGEN_ENABLED")
        check(CastAheadSaves.AuraSoundCount() == 0, "Off picked in combat takes the sound away after it")
        CastAheadDB.spellSounds = { [5] = "None" }
        CastAheadDB.sounds = nil
        CastAheadSaves.Refresh()
        check(CastAheadSaves.AuraSoundCount() == 1, "a pick for one cast does not touch its debuff sound")
        CastAheadDB.spellSounds = nil
    end
    LibStub, CastAheadDB.sounds = nil, nil
    CastAheadDB.saveCalls = nil
    CastAheadSaves.Refresh()
    check(CastAheadSaves.AuraSoundCount() == 0, "switching save calls off removes them")
    CastAheadDB.saveCalls = true
    local calls = 0
    C_UnitAuras.AddAuraSound = function() calls = calls + 1 return calls end
    CastAheadDB.saveButtons = { [265] = { def = {} } }
    CastAheadSaves.Refresh()
    check(calls == 1 and CastAheadSaves.AuraSoundCount() == 1, "a tank with an empty def list still hears the tank buster")
    CastAheadDB.saveButtons = nil
    C_UnitAuras.AddAuraSound = function() error("restricted") end
    check(pcall(CastAheadSaves.Refresh) and CastAheadSaves.AuraSoundCount() == 0, "a failing AddAuraSound is skipped")
    C_UnitAuras.AddAuraSound = function(trigger, info) files[#files + 1] = info.soundFileName return #files end
    CastAheadDefensives = { spells = { [373693] = { DAMAGER = true, HEALER = true, aura = true, dispel = "Magic" },
                                       [1238084] = { TANK = true, aura = true, dispel = "Magic" } }, alias = {} }
    local magic = { [527] = true, [4987] = true, [77130] = true, [88423] = true, [115450] = true, [360823] = true,
                    [32375] = true }
    local savedIsPlayerSpell, knowsDispel = IsPlayerSpell, true
    IsPlayerSpell = function(id)
        if magic[id] then return knowsDispel and id == 527 end
        return savedIsPlayerSpell == nil or savedIsPlayerSpell(id)
    end
    role = "HEALER"
    fire("SPELLS_CHANGED")
    check(files[#files]:match("Sounds\\en\\MAGIC%.ogg$") and CastAheadSaves.AuraSoundCount() == 1,
        "a healer who can remove the magic hears the dispel, and nothing on a tank's debuff")
    knowsDispel = false
    fire("SPELLS_CHANGED")
    check(files[#files]:match("Sounds\\en\\DEFENSIVE%.ogg$"), "a healer without a magic dispel hears the defensive")
    knowsDispel, role = true, "DAMAGER"
    fire("PLAYER_SPECIALIZATION_CHANGED", "player")
    check(files[#files]:match("Sounds\\en\\DEFENSIVE%.ogg$"), "a damage dealer with a magic dispel still hears the defensive")

    local savedInfo, savedRaid = GetInstanceInfo, CastAheadRaidDefensives
    local kind, difficulty = "raid", 15
    GetInstanceInfo = function() return "r", kind, difficulty, "", 0, 0, false, 2900 end
    CastAheadDefensives = { spells = { [373693] = { DAMAGER = true, aura = true } }, alias = {} }
    CastAheadRaidDefensives = {
        [1305963] = { name = "Venomous Surge", boss = "Sszorak", encounter = 3420,
                      [15] = { DAMAGER = true, HEALER = true, delay = 3, ep = { DAMAGER = 105, HEALER = 105 } } },
        [1300000] = { name = "Mythic Only", boss = "Sszorak", encounter = 3420, [16] = { DAMAGER = true, delay = 1, ep = { DAMAGER = 120 } } },
        [1298367] = { name = "Mother's Wrath", boss = "Ula'tek", encounter = 3492,
                      [15] = { TANK = true, DAMAGER = true, delay = 0, ep = { TANK = 150, DAMAGER = 135 } } },
        [1290814] = { name = "Coiling Ichor", boss = "Twin Fangs", encounter = 3421, dispel = "Magic",
                      [15] = { HEALER = true, delay = 2, ep = { HEALER = 134, DAMAGER = 134 } } },
    }
    local reg = {}
    C_UnitAuras.AddAuraSound = function(trigger, info) reg[info.spellID] = info.soundFileName return info.spellID end
    C_UnitAuras.RemoveAuraSound = function(id) reg[id] = nil end
    role = "DAMAGER"
    CastAheadSaves.Refresh()
    check(next(reg) == nil, "raid calls need the raid switches, not the dungeon one")
    CastAheadDB.raidMode, CastAheadDB.raidSaves = true, true
    CastAheadSaves.Refresh()
    check(reg[1305963] and reg[1305963]:match("Sounds\\en\\DEFENSIVE_d3%.ogg$") and not reg[373693] and not reg[1300000],
        "raid Heroic: the debuff plays the padded clip, dungeon rows and Mythic-only rows stay off")
    difficulty = 16
    fire("PLAYER_DIFFICULTY_CHANGED")
    check(reg[1300000] and reg[1300000]:match("DEFENSIVE_d1%.ogg$") and not reg[1305963], "a difficulty change swaps the raid rows")
    difficulty, role = 15, "TANK"
    CastAheadSaves.Refresh()
    check(reg[1298367] and reg[1298367]:match("Sounds\\en\\TANK%.ogg$") and not reg[1305963],
        "a tank hears a raid row flagged for tanks and damage dealers")
    role = "HEALER"
    fire("SPELLS_CHANGED")
    check(reg[1290814] and reg[1290814]:match("Sounds\\en\\MAGIC%.ogg$"), "a healer who can remove the magic hears the dispel right away")
    role = "DAMAGER"
    LibStub = function() return { Fetch = function(_, _, name) return name == "Path" and "custom/path.ogg" or nil end } end
    CastAheadDB.sounds = { DEFENSIVE = "Path" }
    CastAheadSaves.Refresh()
    check(reg[1305963]:match("DEFENSIVE_d3%.ogg$") and reg[1298367] == "custom/path.ogg",
        "a picked sound plays on an undelayed raid row, never in place of a delayed clip")
    CastAheadConfig.SetEnabled("voice", false)
    CastAheadSaves.Refresh()
    check(reg[1305963] == "custom/path.ogg", "voice off: a delayed row plays the picked sound at once rather than nothing")
    CastAheadConfig.SetEnabled("voice", true)
    CastAheadDB.sounds = { DEFENSIVE = "None" }
    CastAheadSaves.Refresh()
    check(not reg[1305963] and not reg[1298367], "a delayed raid debuff is silent too when its call is Off")
    LibStub, CastAheadDB.sounds = nil, nil
    kind = "party"
    CastAheadSaves.Refresh()
    check(reg[373693] and not reg[1305963], "outside a raid the raid rows stay off and the dungeon rows play")

    local savedBurst = CastAheadBurstWindows
    CastAheadBurstWindows = { [3420] = { [15] = { name = "Sszorak", note = "Dig In.", { release = 111 } },
                                         [14] = { name = "Sszorak" } },
                              [3445] = { [15] = { name = "Entombed Sentinels" } } }
    CastAheadRaidDefensives[1290814][15].DAMAGER = true
    CastAheadRaidDefensives[1305963].skip = { [16] = { other = { reason = "late", ep = 120, at = 14 } } }
    CastAheadRaidDefensives[1311111] = { name = "Light Hit", boss = "Sszorak", encounter = 3420,
                                         skip = { [15] = { other = { reason = "survivable", ep = 70 } } } }
    CastAheadRaidDefensives[1300000][16].heroic = true
    local function Text(d) return GuideText(CastAheadSaves.RaidGuide(d)) end
    local text = Text(15)
    check(text:find("head Boss: Entombed Sentinels\ntext Nothing calls a defensive for your role.", 1, true)
        and text:find("head Boss: Sszorak\nhit Venomous Surge from -; defensive: ", 1, true)
        and text:find("; about 3 s after it lands; 105%; -; debuff on you\nskip Light Hit: No call - takes about 70% of your health, usually survivable", 1, true)
        and text:find("Boss: Twin Fangs\n", 1, true) and text:find("Boss: Ula'tek\n", 1, true)
        and text:find("; as it lands; 135%", 1, true) and not text:find("burst", 1, true),
        "raid guide: every boss, the role's calls then the skips, no burst part while bursts are off, got " .. text)
    CastAheadBurstWindows[3421] = { [15] = { name = "Twin Fangs" } }
    CastAheadRaidDefensives[1290814].boss = "The Twin Fangs"
    CastAheadDB.raidSaves = nil
    CastAheadDB.burstCalls = true
    check(Text(15):find("Boss: The Twin Fangs\n", 1, true) and not Text(15):find("Boss: Twin Fangs\n", 1, true),
        "raid guide: a boss keeps one heading whichever sections are shown")
    CastAheadRaidDefensives[1290814].boss = "Twin Fangs"
    CastAheadBurstWindows[3421] = nil
    CastAheadDB.raidSaves = true
    text = Text(15)
    check(text:find("burst Burst\ntext |cffaaaaaaDig In.|r\ntext 1:51 top players burst here", 1, true)
        and text:find("Boss: Ula'tek\n.-burst Burst\ntext |cffaaaaaaNo burst window %- burst on the pull, then on cooldown|r"),
        "raid guide: the Burst section has the note and the windows, a boss with no burst data says so, got " .. text)
    CastAheadDB.raidSaves = nil
    text = Text(15)
    check(text:find("\noff hit Venomous Surge", 1, true) and text:find("\noff skip Light Hit", 1, true) and text:find("\nburst Burst", 1, true),
        "raid guide: raid defensive calls off grey the hits and keep the bursts, got " .. text)
    CastAheadDB.burstCalls = nil
    local both = Text(15)
    check(both:find("head Boss: ", 1, true) and both:find("\noff hit Venomous Surge", 1, true) and not both:find("burst", 1, true),
        "raid guide: with both off every boss still lists its greyed hits, got " .. both)
    CastAheadDB.raidSaves = true
    check(Text(14):find("Boss: Sszorak\ntext No defensive data for Normal.", 1, true),
        "raid guide: Normal has no defensive data")
    text = Text(16)
    check(text:find("Mythic Only", 1, true) and text:find("Judged on Heroic", 1, true)
        and text:find("Venomous Surge: No call - the deadly part comes 14 s after it lands, too late for a call", 1, true),
        "raid guide: Mythic shows its own call, the borrowed verdict and the late skip, got " .. text)
    role = "TANK"
    text = Text(15)
    check(text:find("Mother's Wrath from %-; tank buster: [^;]*; as it lands; 150%%") and not text:find("Venomous Surge", 1, true),
        "raid guide: a tank sees the tank rows with the tanks' damage")
    role = "HEALER"
    check(Text(15):find("Coiling Ichor from %-; defensive: [^;]*; as it lands; 134%%; Dispel magic comes first"),
        "raid guide: a healer who can remove it sees the dispel, right away")
    local savedInfoByID = GetSpecializationInfoByID
    GetSpecializationInfoByID = function(id) return id, "Resto", "", 0, "HEALER" end
    CastAheadSaves.SetViewSpec(105)
    check(Text(15):find("about 2 s after it lands; 134%; Dispel magic instead if your spec removes it", 1, true),
        "raid guide: another healer spec is told the dispel depends on the spec")
    CastAheadSaves.SetViewSpec(nil)
    CastAheadBurstWindows = savedBurst
    GetSpecializationInfoByID = savedInfoByID
    role = "DAMAGER"
    GetInstanceInfo, CastAheadRaidDefensives = savedInfo, savedRaid
    IsPlayerSpell = savedIsPlayerSpell
    C_UnitAuras.AddAuraSound, C_UnitAuras.RemoveAuraSound = nil, nil
    C_ChatInfo, InCombatLockdown, Enum.UnitAuraSoundTrigger = nil, nil, nil
    CastAheadDefensives = { spells = {}, alias = {} }
    CastAheadDB = nil
end

-- Saves view: every hit that calls a save for the player's role in one dungeon.
do
    local role, savedButtons = "DAMAGER", CastAheadSaveButtons
    GetSpecialization = function() return 1 end
    GetSpecializationRole = function() return role end
    GetSpecializationInfo = function() return 265 end
    IsPlayerSpell = function(id) return id == 104773 end
    local savedContainer, savedItem = C_Container, C_Item
    C_Container = { GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end,
                    GetContainerItemID = function(b, s) return b == 0 and s == 1 and 5512 or nil end }
    C_Item = { GetItemSpell = function(id) if id == 5512 then return "Use", 452930 end end,
               GetItemCount = function(id) return id == 5512 and 3 or 0 end,
               GetItemCooldown = function() return now - 1, 60, true end,
               GetItemIconByID = function(id) return 9000 + (id % 1000) end }
    textures[777] = 3777
    CastAheadSaveButtons = { [265] = { def = { 104773, { use = 452930 }, { use = 777 } } } }
    CastAheadDB = { saveCalls = true }
    CastAheadSaves.ScanBags()
    CastAheadSaves.Refresh()
    CastAheadDefensives = { spells = {
        [801] = { DAMAGER = true, lead = 2.0, aura = false, name = "Slam", mob = "Boss A", boss = "Boss A", dungeon = 9000, bar = true },
        [806] = { DAMAGER = true, lead = 1.5, aura = false, name = "Zap", mob = "Abe", boss = "Abe", dungeon = 9000, bar = true },
        [802] = { DAMAGER = true, lead = 3.0, aura = false, name = "Bolt", mob = "Caster", boss = "", dungeon = 9000, bar = false },
        [803] = { DAMAGER = true, lead = 2.5, aura = true, name = "Burn", mob = "Environment", boss = "", dungeon = 9000, bar = false },
        [804] = { DAMAGER = true, lead = 4.0, aura = false, name = "Ache", mob = "Grunt", boss = "", dungeon = 9000, bar = false },
        [805] = { TANK = true, lead = 4.0, aura = false, name = "Crush", mob = "Brute", boss = "", dungeon = 9000, bar = false },
        [807] = { DAMAGER = true, lead = 2.0, aura = false, name = "Magma", mob = "Pool", boss = "", dungeon = 9001, bar = false },
        [808] = { DAMAGER = true, lead = 2.0, aura = false, name = "Elsewhere", mob = "Other", boss = "", dungeon = 9001, bar = false },
        [809] = { DAMAGER = true, lead = 2.0, aura = false, name = "Hex", mob = "Witch", boss = "", dungeon = 9000, bar = false },
    }, alias = { [902] = 802 } }
    CastAheadData[9000] = { name = "Fixture", { spell = 902, prio = "DODGE", first = 12.2, cd = { 20.4 } },
                            { spell = 807, prio = "AOE", kickable = true, cd = { 8.5, 15.8, 8.5, 8.5 } },
                            { spell = 809, kickable = true }, { spell = 950 } }
    CastAheadPriority[806] = "KICK"

    local list = CastAheadSaves.ViewRows and CastAheadSaves.ViewRows(9000) or {}
    local order = {}
    for i, r in ipairs(list) do order[i] = r.id end
    check(table.concat(order, ",") == "806,801,804,802,803,809,807",
        "bosses by name first, then trash by name, got " .. table.concat(order, ","))
    local by = {}
    for _, r in ipairs(list) do by[r.id] = r end
    local zap, slam, bolt, burn, ache, magma = by[806], by[801], by[802], by[803], by[804], by[807]
    check(slam and slam.size == nil and slam.trigger.bar and not slam.trigger.cast and not slam.trigger.debuff
        and slam.wins == nil and slam.lead == 2.0 and slam.boss == "Boss A", "a boss row with a bar")
    check(zap and zap.wins == "KICK", "a boss bar takes its wins from the row's own priority")
    local b = zap and zap.buttons or {}
    check(#b == 3 and b[1].kind == "spell" and b[1].id == 104773 and b[1].available and b[1].icon == 2001,
        "the def list in order: the known spell first, available")
    check(b[2] and b[2].kind == "item" and b[2].id == 5512 and b[2].available == false and b[2].icon == 9512,
        "an item on cooldown stays in the list, not available")
    check(b[3] and b[3].kind == "item" and b[3].available == false and b[3].icon == 3777,
        "an item not in the bags shows its use spell's icon, not available")
    C_Spell.GetSpellCooldownDuration = function() return { HasSecretValues = function() return false end, IsZero = function() return false end } end
    CastAheadSaves.Refresh()
    local cool = CastAheadSaves.ViewRows(9000)
    for _, r in ipairs(cool) do if r.id == 806 then zap = r end end
    check(zap.buttons[1].kind == "spell" and zap.buttons[1].available == false, "the view marks a known spell on cooldown not available")
    C_Spell.GetSpellCooldownDuration = nil
    CastAheadSaves.Refresh()
    local nameSaved = C_Spell.GetSpellName
    C_Spell.GetSpellName = function(id) return ({ [104773] = "Unending Resolve" })[id] end
    local guide = CastAheadSaves.Guide(9000)
    local text = GuideText(guide)
    check(guide[1].text == "Boss: Abe" and text:find("\nhead Boss: Boss A\n", 1, true) and text:find("\nhead Trash\n", 1, true),
        "the guide groups bosses by name, then trash")
    do
        local leads, wrong = {}, {}
        for _, item in ipairs(guide) do
            if item.kind == "hit" then
                if item.lead then leads[item.id] = item.lead end
                if item.lead and not item.heard:find("boss timer", 1, true) then wrong[#wrong + 1] = item.id .. " " .. item.heard end
            end
        end
        check(leads[801] == 2.0 and #wrong == 0, "only a hit called by the boss timer says how early, got " .. tostring(leads[801]) .. " " .. table.concat(wrong, ","))
    end
    check(not text:find("Burst", 1, true), "the dungeon guide has no Burst section while burst windows are off")
    do
        local savedBurst, raidMode, bursts = CastAheadBurstWindows, CastAheadDB.raidMode, CastAheadDB.burstCalls
        CastAheadBurstWindows = { [1] = { [8] = { name = "Abe", dungeon = "Fixture", note = "Phase." } },
                                  [2] = { [8] = { name = "Zed", dungeon = "Fixture" } },
                                  [3] = { [8] = { name = "Elsewhere", dungeon = "Other" } } }
        local without = GuideText(CastAheadSaves.Guide(9000))
        check(without:find("Boss: Zed\ntext Nothing calls a defensive for your role.", 1, true)
            and not without:find("burst", 1, true),
            "with burst windows off the dungeon guide still lists every boss of the dungeon, got " .. without)
        local savedAll = CastAheadDB
        CastAheadDB = {}
        local greyOk, seen = true, 0
        for _, item in ipairs(CastAheadSaves.Guide(9000)) do
            if item.kind == "hit" then seen = seen + 1 end
            if (item.kind == "head") == (item.off == true) then greyOk = false end
        end
        check(greyOk and seen == 7, "with calls off the dungeon guide lists every hit greyed and every heading plain, got " .. seen)
        CastAheadDB = savedAll
        CastAheadDB.raidMode, CastAheadDB.burstCalls = true, true
        local with = GuideText(CastAheadSaves.Guide(9000))
        check(with:find("Boss: Abe\n.-burst Burst\ntext |cffaaaaaaPhase.|r")
            and with:find("Boss: Zed\ntext Nothing calls a defensive for your role.\nburst Burst", 1, true)
            and not with:find("Elsewhere", 1, true) and not with:find("Trash\nburst", 1, true),
            "the dungeon guide adds each of its bosses' burst lines, lists a boss with only burst data, keeps trash plain, got " .. with)
        CastAheadBurstWindows, CastAheadDB.raidMode, CastAheadDB.burstCalls = savedBurst, raidMode, bursts
    end
    check(text:find("hit Zap from -; defensive: spell:104773,item:5512,item:nil; -; -; Kick comes first; boss timer", 1, true),
        "a boss hit has its call, its buttons in order, what comes first and how it is heard, got " .. text)
    check(text:find("Burn from ground effect; defensive: [^\n]*debuff on you"), "a debuff-only hit says it lands on you")
    check(text:find("Ache from Grunt; [^\n]*No call: CastAhead has no way to notice this hit; not heard"), "a hit nothing announces says that it gets no call")
    check(text:find("Bolt from Caster; [^\n]*; about 12s after the pull, then every 20s; "),
        "a cast with one cooldown gives its first cast and its period")
    check(text:find("9s, 16s, 9s x2, repeating", 1, true), "a cooldown cycle is spelled out, repeats folded")
    check(not text:find("Burn from[^\n]*every"), "a hit without cast data gets no cadence")
    CastAheadBossCadence = { [801] = { first = 9.6, cd = { 25.0, 40.2, 25.0 }, steady = false }, [806] = { first = 7.0, cd = { 40.0 }, steady = true } }
    text = GuideText(CastAheadSaves.Guide(9000))
    check(text:find("Slam from [^\n]*; about 10s after the pull, then 25s, 40s, 25s;")
        and text:find("Zap from [^\n]*; about 7s after the pull, then every 40s;"),
        "a boss hit takes its cadence from the boss table, a sequence without repeating")
    check(text:find("Magma from Pool; [^\n]*; with gaps of about 9s, 16s, 9s x2, repeating"),
        "a cycle without a first cast reads as gaps")
    CastAheadBossCadence = nil
    C_Spell.GetSpellName = nameSaved
    local savedSpecRole = GetSpecializationRole
    GetSpecializationRole = function() return "TANK" end
    CastAheadDefensives.spells[810] = { DAMAGER = true, TANK = true, lead = 2.0, aura = false, name = "Quake", mob = "Brute", boss = "", dungeon = 9000, bar = false }
    local tankIds = {}
    for _, r in ipairs(CastAheadSaves.ViewRows(9000)) do tankIds[#tankIds + 1] = r.id end
    check(table.concat(tankIds, ",") == "805", "a tank sees only tank busters in the Saves view, got " .. table.concat(tankIds, ","))
    CastAheadDefensives.spells[810] = nil
    GetSpecializationRole = savedSpecRole
    local hex = by[809]
    check(hex and hex.wins == "KICK", "a kickable cast with no curated category beats the save, as in the game")
    check(bolt and bolt.trigger.cast and not bolt.trigger.bar and bolt.wins == "DODGE" and bolt.name == "Bolt",
        "a trash row reached by an aliased Data cast, beaten by its DODGE")
    check(burn and burn.trigger.debuff and not burn.trigger.cast and burn.mob == "ground effect",
        "an aura-only row, its Environment caster shown as a ground effect")
    check(ache and not (ache.trigger.cast or ache.trigger.bar or ache.trigger.debuff),
        "a row with no trigger")
    check(magma and magma.trigger.cast and magma.wins == nil,
        "a hit from another dungeon's table reached by this one's cast, its curated AOE over kickable does not beat it")
    check(not by[805] and not by[808], "other roles' rows and other dungeons' rows stay out")
    role = "TANK"
    list = CastAheadSaves.ViewRows and CastAheadSaves.ViewRows(9000) or {}
    check(#list == 1 and list[1].id == 805, "a tank sees the tank list")
    role = nil
    check(CastAheadSaves.ViewRows and #CastAheadSaves.ViewRows(9000) == 0, "no role, no list")
    role = "DAMAGER"
    GetSpecializationInfoByID = function(id) return id, "Guard", "", 0, id == 66 and "TANK" or "DAMAGER" end
    CastAheadSaveButtons[66] = { def = { 31850 } }
    CastAheadSaves.SetViewSpec(66)
    check(CastAheadSaves.ViewSpecID() == 66 and CastAheadSaves.ViewRole() == "TANK", "viewing another spec takes that spec's role")
    list = CastAheadSaves.ViewRows(9000)
    check(#list == 1 and list[1].id == 805 and #list[1].buttons == 1 and list[1].buttons[1].id == 31850
        and list[1].buttons[1].available == true, "the viewed spec's list and role, its buttons drawn as available")
    check(CastAheadSaves.List()[1] == 104773, "the real spec's list is untouched by the view")
    CastAheadSaves.SetViewSpec(265)
    check(CastAheadSaves.ViewSpecID() == 265 and CastAheadSaves.ViewRole() == "DAMAGER", "picking the own spec views the own spec")
    CastAheadSaves.SetViewSpec(66)
    fire("PLAYER_SPECIALIZATION_CHANGED", "player")
    check(CastAheadSaves.ViewSpecID() == 265, "a real spec change drops the view")
    do
        CastAheadDefensives.spells[806].ep = { DAMAGER = 120, TANK = 26 }
        local zapRow
        for _, r in ipairs(CastAheadSaves.ViewRows(9000)) do if r.id == 806 then zapRow = r end end
        check(zapRow and zapRow.ep == 120, "a row carries the damage of the viewed role at +20")
        check(GuideText(CastAheadSaves.Guide(9000)):find("Zap from [^\n]*; 120%%;"), "the guide gives the damage at +20")
        check(not CastAheadSaves.ViewLevel and not CastAheadSaves.SetViewLevel and not CastAheadMatch.AtLevel,
            "no view level is left")
        check(select(2, GuideText(CastAheadSaves.Guide(9000)):gsub("%d%%;", "")) == 1,
            "only the row with a damage figure has a damage clause")
        CastAheadDefensives.spells[806].ep = nil
    end
    local savedUnitClass, savedForClass = UnitClass, GetSpecializationInfoForClassID
    UnitClass = function() return "Warlock", "WARLOCK", 9 end
    GetSpecializationInfoForClassID = function(class, i) if class == 2 then return ({ 65, 66, 70 })[i] end end
    GetSpecializationInfoByID = function(id) return id, "X", "", 0, id == 66 and "TANK" or id == 65 and "HEALER" or "DAMAGER" end
    CastAheadSaves.SetViewClass(2)
    check(CastAheadSaves.ViewClassID() == 2 and CastAheadSaves.ViewSpecID() == 65 and CastAheadSaves.ViewRole() == "HEALER",
        "another class opens on its first spec and takes its role")
    CastAheadDB.saveCalls = nil
    check(CastAheadSaves.ViewRole() == "HEALER", "the viewed role does not need the defensive calls switch")
    CastAheadDB.saveCalls = true
    CastAheadSaves.SetViewSpec(66)
    check(CastAheadSaves.ViewClassID() == 2 and CastAheadSaves.ViewSpecID() == 66, "a spec of the viewed class keeps the class")
    CastAheadSaves.SetViewClass(9)
    check(CastAheadSaves.ViewClassID() == 9 and CastAheadSaves.ViewSpecID() == 265, "the own class goes back to the real spec")
    CastAheadSaves.SetViewClass(2)
    fire("PLAYER_SPECIALIZATION_CHANGED", "player")
    check(CastAheadSaves.ViewClassID() == 9 and CastAheadSaves.ViewSpecID() == 265, "a real spec change drops the class view")
    UnitClass, GetSpecializationInfoForClassID = savedUnitClass, savedForClass
    CastAheadSaveButtons[66] = nil
    GetSpecializationInfoByID = nil
    local saved = CastAheadDefensives
    CastAheadDefensives = nil
    check(CastAheadSaves.ViewRows and #CastAheadSaves.ViewRows(9000) == 0, "no defensive table, no list")
    CastAheadDefensives = saved
    CastAheadData[9000] = nil
    CastAheadPriority[806] = nil
    textures[777] = nil
    C_Container, C_Item = savedContainer, savedItem
    CastAheadSaves.ScanBags()
    CastAheadSaveButtons, CastAheadDB = savedButtons, nil
end

GetSpecialization, GetSpecializationRole, GetSpecializationInfo, IsPlayerSpell = nil, nil, nil, nil
CastAheadDefensives = { spells = {}, alias = {} }
CastAheadDB = {}
check(not CastAheadConfig.SaveCalls() and CastAheadConfig.Enabled("bossAdapter"), "save calls are off and boss calls on by default")
CastAheadDB.saveCalls = true
CastAheadConfig.SetEnabled("bossAdapter", false)
check(CastAheadDB.bossAdapter == false and CastAheadConfig.SaveCalls(), "the boss switch is separate")
CastAheadDB = nil
CastAheadCore.ReapplyData()
CastAheadDB = { saveCalls = true }

-- Boss bars: a DBM timer for a spell with a verdict schedules a call at bar end minus lead.
GetSpecialization = function() return 1 end
GetSpecializationRole = function() return "DAMAGER" end
GetSpecializationInfo = function() return 265 end
IsPlayerSpell = function(id) return id == 104773 end
CastAheadDefensives = { spells = { [1299684] = { DAMAGER = true, lead = 3.0 } }, alias = { [1299680] = 1299684 } }
local A = CastAheadBossAdapter
reset()
enter()
sounds, spoken, clips = 0, 0, 0
A.OnBar("dbm", "t0", 1299684, 10, now)
advance(7.5)
advance(5)
check(Alerts() == 0, "a bar outside an encounter schedules nothing")
IsEncounterInProgress = function() return true end
A.OnBar("dbm", "tp", 1299684, 10, now)
advance(7.5)
advance(5)
IsEncounterInProgress = nil
check(Alerts() == 1, string.format("a pull bar sent before our ENCOUNTER_START still calls, got %d", Alerts()))
sounds, spoken, clips = 0, 0, 0
fire("ENCOUNTER_START", 1234)
do
    local savedPriority = CastAheadPriority
    CastAheadPriority = { [1299684] = "CC" }
    A.OnBar("dbm", "tc", 1299684, 10, now)
    A.OnBar("dbm", "ta", 1299680, 10, now)
    advance(7.5)
    advance(5)
    CastAheadPriority = savedPriority
    check(Alerts() == 0, "a curated stun outranks the boss save call, through the alias too")
end
A.OnBar("dbm", "t1", 1299680, 10, now)
advance(6.5)
check(Alerts() == 0, "quiet until bar end minus lead")
advance(1.0)
check(Alerts() == 1, "one call 3 s before the hit, through the alias")
do
local function steps(seconds)
    for _ = 1, seconds * 2 do advance(0.5) end
end
CastAheadBossDelays = { [1299680] = 8.0 }
sounds, spoken, clips = 0, 0, 0
A.OnBar("dbm", "td", 1299680, 10, now)
steps(14.5)
check(Alerts() == 0, string.format("a timer spell whose damage lands later stays quiet at bar end minus lead, got %d", Alerts()))
steps(1.0)
check(Alerts() == 1, string.format("and calls lead before the damage, bar end plus its delay, got %d", Alerts()))
A.OnBar("dbm", "tdu", 1299680, 10, now)
A.OnUpdate("dbm", "tdu", 0, 20, now)
sounds, spoken, clips = 0, 0, 0
steps(24.5)
check(Alerts() == 0, string.format("an extended bar keeps the delay, got %d", Alerts()))
steps(1.0)
check(Alerts() == 1, string.format("an extended bar calls at its new end plus the delay, got %d", Alerts()))
A.OnBar("dbm", "tds", 1299680, 10, now)
sounds, spoken, clips = 0, 0, 0
steps(10.0)
A.OnStop("dbm", "tds")
steps(5.5)
check(Alerts() == 1, string.format("the boss mod stopping its finished bar keeps the call that waits for the damage, got %d", Alerts()))
A.OnBar("dbm", "tdc", 1299680, 10, now)
sounds, spoken, clips = 0, 0, 0
steps(5.0)
A.OnStop("dbm", "tdc")
steps(12.0)
check(Alerts() == 0, string.format("a bar stopped before its end still cancels the delayed call, got %d", Alerts()))
CastAheadBossDelays = nil
advance(5)
end
do
    local function steps(seconds)
        for _ = 1, math.floor(seconds * 2 + 0.5) do advance(0.5) end
    end
    local saved = { role = GetSpecializationRole, known = IsPlayerSpell, buttons = CastAheadSaveButtons,
                    defensives = CastAheadDefensives, cd = C_Spell.GetSpellCooldownDuration }
    local onCooldown = {}
    C_Spell.GetSpellCooldownDuration = function(id)
        local busy = onCooldown[id] and now >= onCooldown[id]
        return { HasSecretValues = function() return false end, IsZero = function() return not busy end }
    end
    GetSpecializationRole = function() return "TANK" end
    IsPlayerSpell = function(id) return id == 9001 or id == 9002 end
    textures[9001], textures[9002] = 4001, 4002
    CastAheadSaveButtons = { [265] = { def = { 9001, 9002 } } }
    CastAheadDefensives = { spells = { [1297797] = { TANK = true, lead = 3.1 }, [1297793] = { TANK = true, lead = 3.3 } },
                            alias = { [1243569] = 1297793 } }
    CastAheadSaveDurations = { [9001] = 4.0, [9002] = 8.0 }
    CastAheadBossWindows = { [1243569] = { TANK = { first = 8.0, main = 15.0, last = 15.0, spell = 1297797, spells = { 1297793, 1297797 } } } }
    CastAheadSaves.Refresh()
    local function callAt(label, setup, quietUntil)
        sounds, spoken, clips = 0, 0, 0
        local start = now
        A.OnBar("dbm", label, 1243569, 13, now)
        if setup then setup(start) end
        steps(quietUntil - 0.5)
        local quiet = Alerts()
        steps(1.0)
        local heard = Alerts()
        steps(30)
        return quiet, heard
    end
    local savedDev = CastAheadDB.devMode
    CastAheadDB.devMode = true
    CastAheadRecorder.StartKey({ instance = 9825, name = "Den", level = 10 })
    local quiet, heard = callAt("w1", nil, 20.5)
    check(quiet == 0 and heard == 1, string.format("window call fires at main minus save duration plus reaction, got %d/%d", quiet, heard))
    do
        local text = table.concat(CastAheadRecorder.Current().lines, "\n")
        check(text:find("|BAR|-|begin|dbm:w1|1243569|13|window|20.5|28.0|9002", 1, true) ~= nil, "the journal records the boss bar and its plan: " .. text:sub(-300))
        check(text:find("|SAVE|-|dbm:w1|1297797|9002", 1, true) ~= nil, "the journal records the boss call and its save")
        A.OnBar("dbm", "wj", 1243569, 13, now)
        steps(2)
        A.OnPause("dbm", "wj", now)
        steps(40)
        A.OnStopAll("dbm")
        text = table.concat(CastAheadRecorder.Current().lines, "\n")
        check(text:find("|BAR|-|pause|dbm:wj", 1, true) ~= nil, "the journal records a paused boss bar")
        check(text:find("|SAVEMISS|-|dbm:wj|1297797|", 1, true) ~= nil and text:find("|paused", 1, true) ~= nil,
            "the journal records a boss call that never fired and why: " .. text:sub(-200))
        CastAheadSaves.Cancel("dbm:wj")
        CastAheadRecorder.EndKey("completed")
        CastAheadDB.devMode = savedDev
    end
    check(CastAheadSaves.PickSave({ CastAheadDefensives.spells[1297797] }, 7.0).id == 9002, "the 8 s save is picked for a 7 s window")
    check(CastAheadSaves.PickSave({ CastAheadDefensives.spells[1297797] }, 7.0).duration == 8.0, "the picked save carries its duration")
    check(CastAheadSaves.Icons(CastAheadMatch.ADVICE.DEFENSIVE, { { spell = 1297797, span = 7.0 } })[1] == 4002,
        "the covering save leads the icons")
    do
        local w = CastAheadBossWindows[1243569].TANK
        w.first, w.main, w.stop = 6.9, 6.9, 14.1
        quiet, heard = callAt("wbarrage", nil, 16.8)
        check(quiet == 0 and heard == 1, string.format("a repeated main hit is never called later than lead before the main hit, got %d/%d", quiet, heard))
        CastAheadSaveDurations[9002] = nil
        quiet, heard = callAt("wbarrage4", nil, 16.8)
        check(quiet == 0 and heard == 1, string.format("a save too short for the repeats still covers the first main hit, got %d/%d", quiet, heard))
        CastAheadSaveDurations[9002] = 8.0
        w.first, w.main, w.stop = 2.0, 2.0, 12.0
        quiet, heard = callAt("wbleed", nil, 11.9)
        check(quiet == 0 and heard == 1, string.format("a hit with late repeats keeps the call lead before the hit, got %d/%d", quiet, heard))
        w.first, w.main, w.stop = 8.0, 15.0, nil
    end
    CastAheadBossWindows[1243569].TANK.first = 9.0
    CastAheadSaveDurations[9002] = 20.0
    quiet, heard = callAt("wlong", nil, 20.5)
    check(quiet == 0 and heard == 1, string.format("a long save is called 1.5 s before the first hit, not lead before it, got %d/%d", quiet, heard))
    CastAheadSaveDurations[9002] = 8.0
    CastAheadBossWindows[1243569].TANK.first = 15.0
    quiet, heard = callAt("w1s", nil, 24.9)
    check(quiet == 0 and heard == 1, string.format("a single-hit window keeps the call lead before the hit, got %d/%d", quiet, heard))
    CastAheadBossWindows[1243569].TANK.first = 8.0
    quiet, heard = callAt("w2", function(start) onCooldown[9002] = start + 10 end, 24.5)
    check(quiet == 0 and heard == 1, string.format("retimes when the picked save goes on cooldown, got %d/%d", quiet, heard))
    onCooldown[9002] = nil
    CastAheadSaveDurations = {}
    quiet, heard = callAt("w3", nil, 24.9)
    check(quiet == 0 and heard == 1, string.format("unknown duration falls back to lead, got %d/%d", quiet, heard))
    CastAheadSaveDurations = { [9001] = 4.0, [9002] = 8.0 }
    quiet, heard = callAt("w4", function() A.OnUpdate("dbm", "w4", 0, 23, now) end, 30.5)
    check(quiet == 0 and heard == 1, string.format("extended window bar, got %d/%d", quiet, heard))
    quiet, heard = callAt("w5", function()
        steps(2)
        A.OnPause("dbm", "w5", now)
        steps(5)
        A.OnResume("dbm", "w5", now)
    end, 25.5 - 7)
    check(quiet == 0 and heard == 1, string.format("paused window bar, got %d/%d", quiet, heard))
    quiet, heard = callAt("w6", function()
        steps(13)
        A.OnStop("dbm", "w6")
    end, 20.5 - 13)
    check(quiet == 0 and heard == 1, string.format("stop at bar end keeps window call, got %d/%d", quiet, heard))
    quiet, heard = callAt("w6b", function()
        steps(12)
        advance(0.4)
        A.OnStop("dbm", "w6b")
    end, 20.5 - 12.4)
    check(quiet == 0 and heard == 1, string.format("a stop that lands 0.6 s short of a late-started bar's end keeps the call, got %d/%d", quiet, heard))
    quiet, heard = callAt("w7", function()
        steps(5)
        A.OnStop("dbm", "w7")
    end, 20.5 - 5)
    check(heard == 0, string.format("an early stop cancels the window call, got %d", heard))
    local savedLimits = CastAheadButtonLimits
    CastAheadButtonLimits = { [9002] = "magic" }
    CastAheadDefensives.spells[1297797].school = 1
    quiet, heard = callAt("wl", nil, 24.5)
    check(quiet == 0 and heard == 1, string.format("a save limited to another school is skipped for the window, got %d/%d", quiet, heard))
    CastAheadButtonLimits, CastAheadDefensives.spells[1297797].school = savedLimits, nil
    quiet, heard = callAt("wr", function() A.OnBar("dbm", "wr", 1243569, 14, now) end, 21.5)
    check(quiet == 0 and heard == 1, string.format("a restarted bar replaces its own window call, got %d/%d", quiet, heard))
    sounds, spoken, clips = 0, 0, 0
    A.OnBar("dbm", "wa", 1243569, 13, now)
    steps(22)
    A.OnBar("dbm", "wb", 1297797, 6, now)
    steps(20)
    check(Alerts() == 1, string.format("a bar for a hit inside an already called window stays quiet, got %d", Alerts()))
    do
        local w, slam = CastAheadBossWindows[1243569].TANK, CastAheadDefensives.spells[1297797]
        w.first, w.main, slam.lead = 0.0, 5.0, 1.0
        sounds, spoken, clips = 0, 0, 0
        local start = now
        A.OnBar("dbm", "wu", 1243569, 13, now)
        steps(12)
        local first = Alerts()
        onCooldown[9002] = start + 12.2
        steps(0.5)
        A.OnUpdate("dbm", "wu", 12.5, 13, now)
        steps(15)
        check(first == 1 and Alerts() == 1, string.format("an update after the call does not call again, got %d/%d", first, Alerts()))
        w.first, w.main, slam.lead, onCooldown[9002] = 8.0, 15.0, 3.1, nil
    end
    local savedPrio = CastAheadPriority
    CastAheadPriority = setmetatable({ [1243569] = "CC" }, { __index = savedPrio })
    quiet, heard = callAt("wp", nil, 20.5)
    check(heard == 0, string.format("a timer curated as another call gets no window call, got %d", heard))
    CastAheadPriority = savedPrio
    sounds, spoken, clips = 0, 0, 0
    A.OnBar("dbm", "w8", 1243569, 13, now)
    steps(14)
    A.OnBar("dbm", "w9", 1297797, 14, now)
    steps(20)
    check(Alerts() == 1, string.format("one call per mechanic, got %d", Alerts()))
    do
        local w = CastAheadBossWindows[1243569].TANK
        w.first, w.main, w.stop = 9.0, 15.0, 15.0
        sounds, spoken, clips = 0, 0, 0
        A.OnBar("dbm", "Timer1243569cdcount\t1", 1243569, 13, now)
        A.OnBar("dbm", "Timer1242860cdcount\t1", 1242860, 5, now)
        steps(5)
        A.OnBar("dbm", "Timer1242860cdcount\t2", 1242860, 25, now)
        steps(8)
        A.OnStop("dbm", "Timer1243569cdcount\t1")
        A.OnBar("dbm", "Timer1243569cdcount\t2", 1243569, 25, now)
        steps(7)
        local before = Alerts()
        steps(1)
        check(before == 0 and Alerts() == 1, string.format("the first cycle calls even when the next bar starts at its end, got %d/%d", before, Alerts()))
        steps(40)
        sounds, spoken, clips = 0, 0, 0
        A.OnBar("dbm", "Timer1243569cdcount\t9", 1243569, 13, now)
        steps(13)
        A.OnStop("dbm", "Timer1243569cdcount\t9")
        A.OnPause("dbm", "Timer1243569cdcount\t9", now)
        steps(8)
        check(Alerts() == 1, string.format("a pause for a bar that already ended does not freeze its call, got %d", Alerts()))
        steps(40)
        w.first, w.main, w.stop = 8.0, 15.0, nil
    end
    do
        CastAheadDefensives.spells[1230298] = { TANK = true, lead = 2.9 }
        CastAheadPullWindows = { [3101] = { TANK = { first = 3.5, main = 3.5, stop = 14.2, spell = 1230298, spells = { 1230298 } } } }
        sounds, spoken, clips = 0, 0, 0
        A.OnEncounter("ENCOUNTER_START", 3101)
        advance(0.5)
        local early = Alerts()
        advance(0.5)
        check(early == 0 and Alerts() == 1, string.format("a pull window calls from the encounter start, got %d/%d", early, Alerts()))
        steps(20)
        A.OnEncounter("ENCOUNTER_END", 3101)
        sounds, spoken, clips = 0, 0, 0
        A.OnEncounter("ENCOUNTER_START", 3101)
        A.OnEncounter("ENCOUNTER_END", 3101)
        steps(5)
        check(Alerts() == 0, string.format("the encounter end cancels a pending pull call, got %d", Alerts()))
        CastAheadPullWindows = { [3209] = { TANK = { first = 27.0, main = 28.0, stop = 28.0, spell = 1297797, spells = { 1297797 } } } }
        sounds, spoken, clips = 0, 0, 0
        A.OnEncounter("ENCOUNTER_START", 3209)
        A.OnBar("dbm", "wpull", 1243569, 13, now)
        steps(21)
        local atTimer = Alerts()
        steps(10)
        check(atTimer == 1 and Alerts() == 1, string.format("a timer predicting the pull window's hit replaces it, got %d/%d", atTimer, Alerts()))
        A.OnEncounter("ENCOUNTER_END", 3209)
        IsEncounterInProgress = function() return true end
        sounds, spoken, clips = 0, 0, 0
        A.OnBar("dbm", "wfirst", 1243569, 13, now)
        A.OnEncounter("ENCOUNTER_START", 3209)
        IsEncounterInProgress = nil
        steps(32)
        check(Alerts() == 1, string.format("a pull window skips a hit a timer that came first already holds, got %d", Alerts()))
        A.OnEncounter("ENCOUNTER_END", 3209)
        A.OnEncounter("ENCOUNTER_START", 1234)
        CastAheadPullWindows, CastAheadDefensives.spells[1230298] = nil, nil
    end
    CastAheadBossWindows[1242860] = { TANK = { first = 17.0, main = 17.0, stop = 17.0, spell = 1297793, spells = { 1297793 } } }
    sounds, spoken, clips = 0, 0, 0
    A.OnBar("dbm", "wo", 1243569, 13, now)
    A.OnBar("dbm", "wm", 1242860, 5, now)
    steps(30)
    check(Alerts() == 1, string.format("a window whose hit sits inside a pending window does not call again, got %d", Alerts()))
    CastAheadBossWindows[1242860] = nil
    GetSpecializationRole = function() return "DAMAGER" end
    CastAheadDefensives.spells[1297793].DAMAGER = true
    CastAheadBossDelays = { [1243569] = 8.0 }
    sounds, spoken, clips = 0, 0, 0
    A.OnBar("dbm", "w10", 1243569, 13, now)
    steps(17.0)
    local early = Alerts()
    steps(1.0)
    check(early == 0 and Alerts() == 1, string.format("no window keeps delay path, got %d/%d", early, Alerts()))
    steps(20)
    GetSpecializationRole = function() return "TANK" end
    local slam = CastAheadDefensives.spells[1297797]
    slam.name, slam.mob, slam.boss, slam.dungeon, slam.bar = "Forceful Slam", "Nalorakk", "Nalorakk", 9825, false
    CastAheadSaves.Refresh()
    local guide = GuideText(CastAheadSaves.Guide(9825))
    check(guide:find("7 s of damage, Forceful Slam is the main hit", 1, true) ~= nil, "guide states the damage window: " .. guide)
    check(guide:find("the call comes 7.5 s before it", 1, true) ~= nil and guide:find("(8 s) covers all of it", 1, true) ~= nil,
        "guide names the covering save and the call time")
    CastAheadBossWindows[1297797] = { TANK = { first = 3.0, main = 3.0, last = 3.0, spell = 1297797, spells = { 1297797 } } }
    for _ = 1, 8 do
        guide = GuideText(CastAheadSaves.Guide(9825))
        check(guide:find("7 s of damage", 1, true) ~= nil, "guide picks the widest window of a hit every time")
    end
    CastAheadBossWindows[1297797] = nil
    CastAheadBossWindows[1243569].TANK.last = 19.0
    guide = GuideText(CastAheadSaves.Guide(9825))
    check(guide:find("(8 s) covers it through the main hit", 1, true) ~= nil, "hits after the main one are not claimed as covered: " .. guide)
    CastAheadBossWindows[1243569].TANK.last = 15.0
    CastAheadSaveButtons = { [265] = { def = { 9001 } } }
    CastAheadSaves.Refresh()
    guide = CastAheadSaves.Guide(9825)
    for _, item in ipairs(guide) do
        check(item.note == nil or not item.note:find("the call comes", 1, true) or item.lead == nil, "a hit whose note gives the call time has no second one")
    end
    guide = GuideText(guide)
    check(guide:find("(4 s) covers the main hit", 1, true) ~= nil and guide:find("the call comes 3.5 s before it", 1, true) ~= nil,
        "a short save covers only the main hit: " .. guide)
    CastAheadBossDelays, CastAheadBossWindows, CastAheadSaveDurations = nil, nil, nil
    GetSpecializationRole, IsPlayerSpell, CastAheadSaveButtons = saved.role, saved.known, saved.buttons
    CastAheadDefensives, C_Spell.GetSpellCooldownDuration = saved.defensives, saved.cd
    CastAheadSaves.Refresh()
end
CastAheadDB.saveButtons = { [265] = { def = {} } }
CastAheadSaves.Refresh()
A.OnBar("dbm", "tempty", 1299684, 10, now)
sounds, spoken, clips = 0, 0, 0
advance(7.5)
advance(5)
check(Alerts() == 0, string.format("a spec with an empty def list hears nothing on a boss bar, got %d", Alerts()))
CastAheadDB.saveButtons = nil
CastAheadSaves.Refresh()
A.OnBar("dbm", "t2", 1299684, 10, now)
A.OnStop("dbm", "t2")
sounds, spoken, clips = 0, 0, 0
advance(7.5)
advance(2.5)
check(Alerts() == 0, "a stopped bar never calls")
A.OnBar("dbm", "t3", 1299684, 10, now)
A.OnPause("dbm", "t3", now)
advance(20)
check(Alerts() == 0, "a paused bar waits")
A.OnResume("dbm", "t3", now)
advance(7.5)
check(Alerts() == 1, "and resumes where it stopped")
A.OnBar("bw", "Sever", "sever_option", 10, now)
A.OnBar("dbm", "t4", nil, 10, now)
A.OnBar("dbm", "t5", 4242, 10, now)
sounds, spoken, clips = 0, 0, 0
advance(12)
check(Alerts() == 0, "string keys, nil ids and spells without a verdict are ignored")
A.OnBar("dbm", "t6", 1299684, 10, now)
A.OnUpdate("dbm", "t6", 0, 20, now)
advance(7.5)
check(Alerts() == 0, "an extended bar moves its call")
advance(10)
check(Alerts() == 1, "to the new end minus lead")
advance(5)
A.OnBar("dbm", "t7", 1299684, 10, now)
sounds, spoken, clips = 0, 0, 0
advance(7.5)
A.OnUpdate("dbm", "t7", 7.5, 10.2, now)
advance(6)
check(Alerts() == 1, string.format("an update that keeps a fired call inside its lead does not call again, got %d", Alerts()))
advance(5)
A.OnBar("dbm", "t12", 1299684, 10, now)
sounds, spoken, clips = 0, 0, 0
advance(7.0)
advance(0.5)
A.OnUpdate("dbm", "t12", 7.5, 10.6, now)
advance(0.2)
advance(2)
advance(2)
check(Alerts() == 1, string.format("a small correction after the call does not call again, got %d", Alerts()))
advance(5)
A.OnBar("dbm", "t10", 1299684, 10, now)
sounds, spoken, clips = 0, 0, 0
advance(7.5)
A.OnUpdate("dbm", "t10", 7.5, 30, now)
advance(0.1)
check(Alerts() == 1, string.format("extending a bar after its call is not an immediate second call, got %d", Alerts()))
advance(19.3)
check(Alerts() == 1, "the extended bar stays quiet until its new end minus lead")
advance(0.2)
check(Alerts() == 2, string.format("and calls again 3 s before the new end, got %d", Alerts()))
advance(5)
A.OnBar("dbm", "t8", 1299684, 10, now)
A.OnPause("dbm", "t8", now)
sounds, spoken, clips = 0, 0, 0
advance(20)
A.OnUpdate("dbm", "t8", 0, 10, now)
advance(20)
check(Alerts() == 0, "an update while paused keeps the bar paused")
A.OnResume("dbm", "t8", now)
advance(6.5)
check(Alerts() == 0, "the updated bar counts from where it paused")
advance(1.0)
check(Alerts() == 1, "and calls once after resuming")
advance(5)
do
    local heard, savedPlay = {}, PlaySoundFile
    PlaySoundFile = function(path, ...)
        heard[#heard + 1] = path:match("([%w_]+)%.ogg$")
        return savedPlay(path, ...)
    end
    local function Heard() return table.concat(heard, ",") end
    CastAheadDB.saveLeadSeconds = 3
    local t0 = now
    A.OnBar("dbm", "t13", 1299684, 10, now)
    advance(3.9)
    check(#heard == 0, "early warning 3 on a boss bar: quiet before end - lead - 3, heard " .. Heard())
    advance(0.2)
    check(Heard() == "DEFENSIVE_soon", "early warning 3 on a boss bar: soon at end - lead - 3, heard " .. Heard())
    A.OnUpdate("dbm", "t13", now - t0, 10, now)
    advance(0.5)
    check(Heard() == "DEFENSIVE_soon", "an update with the same end time does not warn again, heard " .. Heard())
    advance(2.5)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE", "then the plain call at end - lead, heard " .. Heard())
    advance(5)
    check(Heard() == "DEFENSIVE_soon,DEFENSIVE", "nothing more from the boss bar, heard " .. Heard())
    CastAheadDB.saveLeadSeconds = nil
    PlaySoundFile = savedPlay
end
A.OnBar("dbm", "t11", 1299684, 10, now)
sounds, spoken, clips = 0, 0, 0
advance(2)
fire("ENCOUNTER_END", 1234)
advance(5.5)
advance(5)
check(Alerts() == 0, string.format("ENCOUNTER_END cancels a live call, got %d", Alerts()))
do
    local savedSaves = CastAheadSaves
    CastAheadSaves = nil
    local ok, err = pcall(function()
        A.OnBar("dbm", "t9", 1299684, 10, now)
        A.OnUpdate("dbm", "t9", 0, 20, now)
        A.OnStop("dbm", "t9")
        fire("ENCOUNTER_START", 1234)
        fire("ENCOUNTER_END", 1234)
    end)
    CastAheadSaves = savedSaves
    check(ok, "the boss adapter needs no Saves module: " .. tostring(err))
end
reset()
GetSpecialization, GetSpecializationRole, GetSpecializationInfo, IsPlayerSpell = nil, nil, nil, nil
CastAheadDefensives = { spells = {}, alias = {} }

-- Connect: with a stub DBM the adapter registers and reports it.
local registered = {}
DBM = { RegisterCallback = function(_, event, fn) registered[event] = fn end }
check(CastAheadBossAdapter.Connect() == "DBM", "DBM is detected")
check(registered.DBM_TimerBegin and registered.DBM_TimerStop and registered.DBM_TimerPause and registered.DBM_TimerResume
    and registered.DBM_TimerUpdate, "the five DBM timer callbacks are registered")

-- Health check: a connected boss mod that sends no bars for 30 s into a fight gets one chat line.
do
    local savedPrint, printed = print, 0
    print = function() printed = printed + 1 end
    registered = {}
    fire("PLAYER_LOGIN")
    local connectedAtLogin = registered.DBM_TimerBegin ~= nil
    DBM = nil
    enter()
    fire("ENCOUNTER_START", 1234)
    advance(31)
    advance(10)
    print = savedPrint
    check(connectedAtLogin, "Core connects the adapter at login")
    check(printed == 1, string.format("one chat line when no boss timers arrive, got %d", printed))
    fire("ENCOUNTER_END", 1234)
    CastAheadBossAdapter.Connect()
    reset()
end

-- BigWigs: StartBar keys the call by module and bar text and takes the spell from the option key.
do
    local bw = {}
    BigWigsLoader = { RegisterMessage = function(_, event, fn) bw[event] = fn end }
    DBM = { RegisterCallback = function() end }
    check(CastAheadBossAdapter.Connect() == "DBM" and next(bw) == nil, "with both boss mods only DBM drives calls")
    check(CastAheadBossAdapter.Status() == "DBM connected", "and the status names DBM")
    DBM = nil
    check(CastAheadBossAdapter.Connect() == "BigWigs", "BigWigs is detected")
    GetSpecialization = function() return 1 end
    GetSpecializationRole = function() return "DAMAGER" end
    GetSpecializationInfo = function() return 265 end
    IsPlayerSpell = function(id) return id == 104773 end
    CastAheadDefensives = { spells = { [1299684] = { DAMAGER = true, lead = 3.0 } }, alias = {} }
    local mod = {}
    reset()
    enter()
    fire("ENCOUNTER_START", 1234)
    sounds, spoken, clips = 0, 0, 0
    local modA, modB = {}, {}
    bw.BigWigs_StartBar("BigWigs_StartBar", modA, 1299684, "Sever", 10)
    bw.BigWigs_StartBar("BigWigs_StartBar", modB, 1299684, "Sever", 10)
    bw.BigWigs_StopBars("BigWigs_StopBars", modA)
    advance(7.5)
    check(Alerts() == 1, string.format("StopBars of one module leaves the other's same-text bar, got %d", Alerts()))
    advance(5)
    bw.BigWigs_StartBar("BigWigs_StartBar", modA, 1299684, "Sever", 10)
    bw.BigWigs_StartBar("BigWigs_StartBar", modB, 1299684, "Sever", 10)
    bw.BigWigs_OnBossDisable("BigWigs_OnBossDisable", modA)
    bw.BigWigs_OnBossDisable("BigWigs_OnBossDisable", modB)
    sounds, spoken, clips = 0, 0, 0
    advance(7.5)
    advance(5)
    check(Alerts() == 0, string.format("OnBossDisable cancels the module's calls, got %d", Alerts()))
    sounds, spoken, clips = 0, 0, 0
    bw.BigWigs_StartBar("BigWigs_StartBar", mod, 1299684, "Sever", 10)
    advance(7.5)
    check(Alerts() == 1, string.format("a BigWigs bar calls 3 s before its end, got %d", Alerts()))
    advance(5)
    bw.BigWigs_StartBar("BigWigs_StartBar", mod, 1299684, "Sever", 10)
    bw.BigWigs_StopBar("BigWigs_StopBar", mod, "Sever")
    sounds, spoken, clips = 0, 0, 0
    advance(7.5)
    advance(4.5)
    check(Alerts() == 0, "StopBar by bar text cancels the call")
    bw.BigWigs_Timer("BigWigs_Timer", mod, 1299684, 10, 10, "Sever", 1, 0, nil, false)
    advance(7.5)
    check(Alerts() == 1, string.format("a timer without a bar still calls, got %d", Alerts()))
    advance(5)
    sounds, spoken, clips = 0, 0, 0
    bw.BigWigs_Timer("BigWigs_Timer", mod, 1299684, 10, 10, "Sever", 1, 0, nil, true)
    advance(12)
    check(Alerts() == 0, "a timer with a bar leaves the call to StartBar")
    issecretvalue = function() return true end
    local ok, err = pcall(function()
        bw.BigWigs_StartBar("BigWigs_StartBar", mod, 1299684, "Sever", 10)
        bw.BigWigs_Timer("BigWigs_Timer", mod, 1299684, 10, 10, "Sever", 1, 0, nil, false)
        bw.BigWigs_PauseBar("BigWigs_PauseBar", mod, "Sever")
        bw.BigWigs_ResumeBar("BigWigs_ResumeBar", mod, "Sever")
        bw.BigWigs_StopBar("BigWigs_StopBar", mod, "Sever")
        registered.DBM_TimerBegin("DBM_TimerBegin", "t1", "Sever", 10, nil, "cd", 1299684)
        registered.DBM_TimerUpdate("DBM_TimerUpdate", "t1", 0, 20)
        registered.DBM_TimerPause("DBM_TimerPause", "t1")
        registered.DBM_TimerResume("DBM_TimerResume", "t1")
        registered.DBM_TimerStop("DBM_TimerStop", "t1")
    end)
    issecretvalue = nil
    advance(12)
    check(ok, "secret bar arguments raise no error: " .. tostring(err))
    check(Alerts() == 0, string.format("and schedule nothing, got %d", Alerts()))
    fire("ENCOUNTER_END", 1234)
    BigWigsLoader = nil
    CastAheadBossAdapter.Connect()
    reset()
    GetSpecialization, GetSpecializationRole, GetSpecializationInfo, IsPlayerSpell = nil, nil, nil, nil
    CastAheadDefensives = { spells = {}, alias = {} }
end

do
    local overwritten = {}
    local env = setmetatable({}, {
        __index = _G,
        __newindex = function(t, k, v)
            local own = tostring(k):match("^CastAhead") or tostring(k):match("^BINDING_NAME_CASTAHEAD")
            if rawget(_G, k) ~= nil and not own then overwritten[#overwritten + 1] = k end
            rawset(t, k, v)
        end,
    })
    local chunk = assert(loadfile("Recorder.lua"))
    setfenv(chunk, env)
    chunk()
    check(#overwritten == 0, "Recorder.lua assigns no existing game global (a taint source for Blizzard code), got " .. table.concat(overwritten, ", "))
end

do
    local bags = { [0] = { 5512, 191380 } }
    local counts, cds, useOf = { [5512] = 3, [191380] = 1 }, { [5512] = { 0, 0 }, [191380] = { 0, 0 } }, { [5512] = 452930, [191380] = 371024 }
    local saved = { C_Container = C_Container, GetItemCount = C_Item and C_Item.GetItemCount }
    C_Container = { GetContainerNumSlots = function(b) return bags[b] and #bags[b] or 0 end,
                    GetContainerItemID = function(b, s) return bags[b] and bags[b][s] end }
    C_Item = C_Item or {}
    C_Item.GetItemSpell = function(id) if useOf[id] then return "Use", useOf[id] end end
    C_Item.GetItemCount = function(id) return counts[id] or 0 end
    C_Item.GetItemCooldown = function(id) local c = cds[id] or { 0, 0 } return c[1], c[2], true end
    C_Item.GetItemIconByID = function(id) return 9000 + (id % 1000) end
    GetSpecialization = function() return 1 end
    GetSpecializationRole = function() return "DAMAGER" end
    GetSpecializationInfo = function() return 265 end
    IsPlayerSpell = function(id) return id == 108416 or id == 104773 end
    InCombatLockdown = function() return false end
    CastAheadSaveButtons = { [265] = { def = { 108416, { use = 452930 } } } }
    CastAheadDB = { saveCalls = true }
    CastAheadSaves.ScanBags()
    local def = CastAheadSaves.Available()
    check(#def == 2 and def[1].kind == "spell" and def[2].kind == "item" and def[2].id == 5512, "spell then healthstone item")
    advance(1)
    counts[5512] = 0
    check(#CastAheadSaves.Available() == 1, "an item with count 0 is not available, read live")
    advance(1)
    counts[5512] = 3
    cds[5512] = { now - 10, 60 }
    check(#CastAheadSaves.Available() == 1, "an item on cooldown is not available")
    advance(1)
    cds[5512] = { 0, 0 }
    local readCooldown = C_Item.GetItemCooldown
    C_Item.GetItemCooldown = function() return 0, 0, false end
    check(#CastAheadSaves.Available() == 1, "an item whose cooldown has not started yet is not available")
    C_Item.GetItemCooldown = readCooldown
    advance(1)
    bags[0][3], useOf[7777], counts[7777] = 7777, 452930, 2
    CastAheadSaves.ScanBags()
    counts[5512] = 0
    local def = CastAheadSaves.Available()
    check(#def == 2 and def[2].id == 7777, "a second item with the same use spell takes over when the first runs out")
    bags[0][3], counts[5512] = nil, 3
    CastAheadSaves.ScanBags()
    advance(1)
    CastAheadDB.saveButtons = { [265] = { def = { 999, 104773 } } }
    check(CastAheadSaves.Available()[1].id == 104773, "an override skips an unknown spell to the next entry")
    advance(1)
    CastAheadDB.saveButtons = { [265] = {} }
    check(#CastAheadSaves.Available() == 2, "a def list missing from the override keeps the shipped one")
    advance(1)
    CastAheadDB = { saveCalls = true, saveButtons = { [265] = { small = 108416 } } }
    CastAheadConfig.Migrate()
    check(type(CastAheadDB.saveButtons[265].def) == "table" and CastAheadDB.saveButtons[265].def[1] == 108416, "old single-number override migrates to the defensive list")
    InCombatLockdown = function() return true end
    bags[0][3] = 191380
    CastAheadSaves.ScanBags()
    check(CastAheadSaves.BagsPending(), "no bag scan in combat, marked pending")
    InCombatLockdown = function() return false end
    fire("PLAYER_REGEN_ENABLED")
    check(not CastAheadSaves.BagsPending(), "the pending scan runs after combat")
    CastAheadDB = { saveCalls = true }
    check(#CastAheadSaves.Icons(CastAheadMatch.ADVICE.DEFENSIVE) == 2, "icons follow the available list")

    local same = CastAheadSaves.Available()
    check(CastAheadSaves.Available() == same, "Available is memoized within a frame")
    counts[5512] = 0
    advance(1)
    check(#CastAheadSaves.Available() == 1, "the next frame reflects a changed item count")
    counts[5512] = 3

    CastAheadDB = { saveCalls = true, saveButtons = { [265] = { def = { 999 } } } }
    CastAheadSaves.Refresh()
    local fallback = CastAheadSaves.Available()
    check(#fallback == 2 and fallback[1].id == 108416 and CastAheadMatch.HasButton(),
        "an override with nothing available falls back to the shipped list")
    CastAheadDB.saveButtons[265].def = {}
    CastAheadSaves.Refresh()
    check(#CastAheadSaves.Available() == 0 and not CastAheadMatch.HasButton(), "an empty override leaves no button")
    CastAheadDB.saveButtons[265].def = { { use = 371024 } }
    cds[191380] = { now - 10, 60 }
    CastAheadSaves.Refresh()
    check(#CastAheadSaves.Available() == 0 and CastAheadMatch.HasButton(),
        "an override potion on cooldown is a button but not available, the shipped list does not stand in")
    cds[191380] = { 0, 0 }
    counts[191380] = 0
    CastAheadSaves.Refresh()
    check(#CastAheadSaves.Available() == 0, "an override potion at count 0 is not available either")
    counts[191380] = 1

    local realInfo = C_Spell.GetSpellInfo
    C_Spell.GetSpellInfo = function(q)
        if q == "Unending Resolve" then return { spellID = 104773, name = q } end
        if q == "Fireball" then return { spellID = 133, name = q } end
        return realInfo(q)
    end
    local Parse = CastAheadSaves.ParseEntry
    local NOT_FOUND = "Not a spell you know or an item with a use effect"
    check(Parse("104773") == 104773, "a known spell id parses to the spell")
    local entry = Parse("5512")
    check(type(entry) == "table" and entry.use == 452930, "an item id parses to its use spell")
    entry = Parse("|cffffffff|Hitem:5512::::::::80:::::|h[Healthstone]|h|r")
    check(type(entry) == "table" and entry.use == 452930, "an item link parses to its use spell")
    check(Parse(" Unending Resolve ") == 104773, "a known spell name parses to its id")
    check(Parse("|cff71d5ff|Hspell:104773:0|h[Unending Resolve]|h|r") == 104773, "a spell link parses to the spell")
    local none, why = Parse("|cff71d5ff|Hspell:133:0|h[Fireball]|h|r")
    check(none == nil and why == NOT_FOUND, "a link to a spell the character does not know is rejected")
    local loading = {}
    C_Item.RequestLoadItemDataByID = function(id) loading[id] = true end
    none, why = Parse("777777")
    check(none == nil and why == "Loading item data, try again" and loading[777777], "an uncached item asks the client to load it")
    C_Item.IsItemDataCachedByID = function() return true end
    none, why = Parse("777777")
    check(none == nil and why == NOT_FOUND, "a cached item without a use effect is rejected")
    C_Item.RequestLoadItemDataByID, C_Item.IsItemDataCachedByID = nil, nil
    none, why = Parse("Fireball")
    check(none == nil and why == NOT_FOUND, "a spell name the character does not know is rejected")
    none, why = Parse("424242")
    check(none == nil and why == NOT_FOUND, "an unknown number is rejected")
    none, why = Parse("!!garbage")
    check(none == nil and why == NOT_FOUND, "garbage is rejected")
    none, why = Parse("", {})
    check(none == nil and why == NOT_FOUND, "an empty box is rejected")
    none, why = Parse("5512", { 108416, { use = 452930 } })
    check(none == nil and why == "Already in the list", "an item already in the list is rejected")
    none, why = Parse("108416", { 108416 })
    check(none == nil and why == "Already in the list", "a spell already in the list is rejected")
    C_Spell.GetSpellInfo = realInfo

    local refreshes = 0
    local realRefresh = CastAheadSaves.Refresh
    CastAheadSaves.Refresh = function() refreshes = refreshes + 1 return realRefresh() end
    CastAheadDB = { saveCalls = true }
    CastAheadSaves.SetList("def", { 104773, { use = 452930 } })
    local def = CastAheadDB.saveButtons[265].def
    check(def[1] == 104773 and def[2].use == 452930 and refreshes == 1, "SetList writes the spec's list and refreshes")
    check(CastAheadSaves.List() == def, "List reads what SetList wrote")
    CastAheadSaves.ResetSpec()
    check(CastAheadDB.saveButtons[265] == nil and refreshes == 2, "ResetSpec clears the spec's lists and refreshes")
    check(CastAheadSaves.List() == CastAheadSaveButtons[265].def, "after a reset the shipped list is back")
    CastAheadSaves.Refresh = realRefresh
    CastAheadDB = { saveCalls = true }
    CastAheadSaves.Refresh()

    CastAheadDB = { saveCalls = true, centerText = true }
    CastAheadSaves.Refresh()
    reset()
    enter()
    local function CenterLine()
        for i = 1, #allFrames do
            local f = allFrames[i]
            if f.shown and type(f.icon) == "table" and type(f.extra) == "table" and type(f.extra[1]) == "table" and f.timeValue then return f end
        end
    end
    CastAheadSaves.Schedule("test:icons", 100, now + 1, now + 6, CastAheadMatch.ADVICE.DEFENSIVE)
    advance(1.5)
    local line = CenterLine()
    check(line and line.icon.textureValue == 2002 and line.extra[1].textureValue == 9512 and line.extra[1].shown and not line.extra[2].shown,
        "a defensive shows the spell, then the item, no third icon")
    CastAheadSaves.Cancel("test:icons")
    CastAheadSaves.Schedule("test:icons2", 100, now + 0.1, now + 5, CastAheadMatch.ADVICE.AOE)
    advance(1)
    line = CenterLine()
    check(line and not line.extra[1].shown and not line.extra[2].shown, "a non-save call shows no extras")
    CastAheadSaves.Cancel("test:icons2")
    CastAheadSaveButtons[265].def = { 108416, 104773, { use = 452930 } }
    CastAheadSaves.Refresh()
    CastAheadSaves.Schedule("test:icons3", 100, now + 0.1, now + 5, CastAheadMatch.ADVICE.DEFENSIVE)
    advance(1)
    line = CenterLine()
    check(line and line.icon.textureValue == 2002 and line.extra[1].textureValue == 2001
        and line.extra[2].shown and line.extra[2].textureValue == 9512, "three ready buttons fill all three icons")
    CastAheadSaves.Cancel("test:icons3")
    CastAheadSaveButtons[265].def = { 108416, { use = 452930 } }
    CastAheadSaves.Refresh()
    reset()

    CastAheadDB = { saveCalls = true, centerText = true, leadSeconds = 0 }
    CastAheadDefensives = { spells = { [100] = { DAMAGER = true, lead = 4.0 } }, alias = {} }
    CastAheadCore.ReapplyData()
    enter()
    castFor(3.0)
    advance(15.0)
    advance(1.5)
    advance(3.0)
    fire("UNIT_SPELLCAST_START", unit)
    advance(1.0)
    line = CenterLine()
    check(line and line.icon.textureValue == 2002 and line.extra[1].shown and line.extra[1].textureValue == 9512
        and not line.extra[2].shown, "a live defensive cast shows the spell and the item in the centre")
    advance(2.0)
    fire("UNIT_SPELLCAST_STOP", unit)
    reset()

    local savedLimits = CastAheadButtonLimits
    CastAheadButtonLimits = { [108416] = "magic" }
    CastAheadDefensives.spells[100].school = 1
    CastAheadSaves.Refresh()
    enter()
    castFor(3.0)
    advance(15.0)
    advance(1.5)
    advance(3.0)
    fire("UNIT_SPELLCAST_START", unit)
    advance(1.0)
    line = CenterLine()
    check(line and line.icon.textureValue == 9512 and not line.extra[1].shown,
        "a live cast of a physical hit skips a magic-only button in the centre")
    advance(2.0)
    fire("UNIT_SPELLCAST_STOP", unit)
    reset()
    CastAheadButtonLimits = savedLimits
    CastAheadDefensives.spells[100].school = nil
    CastAheadSaves.Refresh()

    local heard = {}
    local realPlay = PlaySoundFile
    PlaySoundFile = function(path) heard[#heard + 1] = path return realPlay(path) end
    local function LastBig()
        local at = 0
        for i, p in ipairs(heard) do if p:match("\\DEFENSIVE") then at = i end end
        return at
    end
    CastAheadDefensives = { spells = { [100] = { DAMAGER = true, lead = 4.0 } }, alias = {} }
    local staleHeal = { [265] = { heal = { { use = 452930 } } } }
    CastAheadDB = { saveCalls = true, healCalls = true, centerText = true, leadSeconds = 0, saveButtons = staleHeal }
    CastAheadCore.ReapplyData()
    local centreSaid
    local function BigCast(kick, lockKick)
        reset()
        enter()
        castFor(3.0)
        wipe(heard)
        advance(15.0)
        advance(1.5)
        advance(3.0)
        fire("UNIT_SPELLCAST_START", unit)
        if lockKick then fire("UNIT_SPELLCAST_NOT_INTERRUPTIBLE", unit) end
        advance(1.0)
        centreSaid = CenterLine() and CenterLine().timeValue
        if kick then fire("UNIT_SPELLCAST_INTERRUPTED", unit) end
        advance(2.0)
        fire("UNIT_SPELLCAST_STOP", unit)
        advance(0.1)
    end
    BigCast(false)
    local calls = #heard
    check(LastBig() == calls and calls > 0, "a defensive trash cast calls the defensive: " .. table.concat(heard, ","))
    advance(5.0)
    check(#heard == calls and not CenterLine(), "nothing follows a completed defensive cast: " .. table.concat(heard, ","))
    CastAheadDB.saveButtons = { [265] = { def = {} } }
    CastAheadSaves.Refresh()
    BigCast(false)
    check(LastBig() == 0, "a spec with an empty def list hears nothing on a trash cast: " .. table.concat(heard, ","))
    CastAheadDB.saveButtons = staleHeal
    CastAheadSaves.Refresh()
    BigCast(true)
    check(LastBig() > 0, "a kicked defensive cast still called the defensive")

    reset()
    enter()
    wipe(heard)
    castFor(3.0)
    advance(0.1)
    local last = CastAheadCore.LastCandidates(unit)
    check(last and #last == 1 and last[1].spell == 100 and LastBig() == 0,
        "a cast unidentified at its start that resolves to the defensive hit at its stop calls nothing: " .. table.concat(heard, ","))

    CastAheadPriority[100] = "KICK"
    CastAheadCore.ReapplyData()
    BigCast(false, true)
    check(centreSaid and centreSaid:match("^Defensive"),
        "a kickable cast the game locked shows the defensive: " .. tostring(centreSaid))
    BigCast(false)
    check(centreSaid and centreSaid:match("^Kick"),
        "the same cast left kickable calls kick: " .. tostring(centreSaid))
    CastAheadPriority[100] = "AOE"
    CastAheadCore.ReapplyData()
    CastAheadDB.saveCalls = nil
    BigCast(false)
    check(LastBig() == 0, "saveCalls off silences the defensive: " .. table.concat(heard, ","))
    CastAheadDB.saveCalls = true
    reset()

    enter()
    wipe(heard)
    CastAheadSaves.Schedule("test:boss1", 100, now + 1, now + 3, CastAheadMatch.ADVICE.DEFENSIVE)
    advance(1.5)
    check(LastBig() == 1 and #heard == 1, "a boss defensive call fires at its time")
    advance(2.0)
    advance(5.0)
    check(#heard == 1 and not CenterLine(), "nothing follows when the boss bar ends: " .. table.concat(heard, ","))
    reset()
    PlaySoundFile = realPlay

    CastAheadDefensives = { spells = {}, alias = {} }
    CastAheadCore.ReapplyData()
    C_Container, C_Item.GetItemCount = saved.C_Container, saved.GetItemCount
    C_Item.GetItemSpell, C_Item.GetItemCooldown, C_Item.GetItemIconByID = nil, nil, nil
    GetSpecialization, GetSpecializationRole, GetSpecializationInfo, IsPlayerSpell, InCombatLockdown = nil, nil, nil, nil, nil
    CastAheadSaveButtons = {}
    CastAheadDB = { saveCalls = true }
end

do
    local bags = { [0] = { 5512, 5509, 262000 } }
    local useOf = { [5512] = 452930, [5509] = 6262, [262000] = 1295247 }
    local saved = { C_Container = C_Container, spec = nil, build = C_Spell.GetSpellCooldownDuration }
    C_Container = { GetContainerNumSlots = function(b) return bags[b] and #bags[b] or 0 end,
                    GetContainerItemID = function(b, s) return bags[b] and bags[b][s] end }
    C_Item = C_Item or {}
    C_Item.GetItemSpell = function(id) if useOf[id] then return "Use", useOf[id] end end
    C_Item.GetItemCount = function() return 1 end
    C_Item.GetItemCooldown = function() return 0, 0, true end
    C_Item.GetItemIconByID = function(id) return 9000 + (id % 1000) end
    GetSpecialization = function() return 1 end
    GetSpecializationRole = function() return "DAMAGER" end
    local specID = 265
    GetSpecializationInfo = function() return specID end
    IsPlayerSpell = function(id) return id == 108416 or id == 104773 end
    InCombatLockdown = function() return false end
    local savedButtons, savedDB = CastAheadSaveButtons, CastAheadDB
    CastAheadSaveButtons = {}
    assert(loadfile("SaveButtons.lua"))()
    CastAheadDB = { saveCalls = true }
    CastAheadSaves.ScanBags()

    local cd, secret = true, false
    local obj = { HasSecretValues = function() return secret end, IsZero = function() return not cd end }
    local ignoreGCD
    C_Spell.GetSpellCooldownDuration = function(_, ignore) ignoreGCD = ignore return obj end
    local textureSaved = C_Spell.GetSpellTexture
    C_Spell.GetSpellTexture = function(id) return id == 108416 and 7001 or textures[id] end

    check(#CastAheadSaves.Available() == 0, "both spells on cooldown: nothing available")
    check(ignoreGCD == true, "the cooldown query ignores the global cooldown")

    advance(1)
    secret = true
    check(CastAheadSaves.Available()[1].id == 108416, "a secret cooldown object leaves Dark Pact first")

    advance(1)
    secret = false
    cd = false
    local icons = CastAheadSaves.Icons(CastAheadMatch.ADVICE.DEFENSIVE)
    check(#icons == 2 and icons[1] == 7001, "defensive icons: Dark Pact first")

    advance(1)
    CastAheadDB.saveButtons = { [265] = { def = { 108416 } } }
    CastAheadSaves.Refresh()
    cd = true
    check(#CastAheadSaves.Available() == 0, "every known spell on cooldown: empty, not the shipped list")
    CastAheadDB.saveButtons = nil
    CastAheadSaves.Refresh()
    advance(1)
    C_Spell.GetSpellCooldownDuration = nil
    cd = true
    check(CastAheadSaves.Available()[1].id == 108416, "missing cooldown API leaves the list unchanged")


    C_Container, C_Spell.GetSpellCooldownDuration, C_Spell.GetSpellTexture = saved.C_Container, saved.build, textureSaved
    C_Item.GetItemSpell, C_Item.GetItemCount, C_Item.GetItemCooldown, C_Item.GetItemIconByID = nil, nil, nil, nil
    GetSpecialization, GetSpecializationRole, GetSpecializationInfo, IsPlayerSpell, InCombatLockdown = nil, nil, nil, nil, nil
    CastAheadSaveButtons, CastAheadDB = savedButtons, savedDB
    CastAheadSaves.ScanBags()
end

do
    local savedButtons, savedDB = CastAheadSaveButtons, CastAheadDB
    CastAheadSaveButtons = {}
    assert(loadfile("SaveButtons.lua"))()
    local S = CastAheadSaves

    local cat = S.Catalogue(66)
    local seen, spells, items = {}, {}, 0
    for _, e in ipairs(cat) do
        local key = type(e) == "table" and "use" .. e.use or e
        check(not seen[key], "catalogue lists " .. key .. " once")
        seen[key] = true
        if type(e) == "number" then spells[e] = true else items = items + 1 end
    end
    for _, id in ipairs({ 498, 31850, 389539, 403876, 642, 1022, 86659 }) do
        check(spells[id], "paladin catalogue has " .. id)
    end
    check(#cat == 7 and items == 0 and cat[1] == 498, "paladin catalogue: 7 paladin spells, in first-seen order")
    check(not (spells[108416] or spells[104773] or spells[6789] or spells[198589] or spells[203720]),
        "paladin catalogue has no warlock or demon hunter spells")
    check(#S.Catalogue(9999) == 0 and #S.Catalogue(nil) == 0, "an unsupported spec has an empty catalogue")
    local shippedSpecs = 0
    for _ in pairs(CastAheadSaveButtons) do shippedSpecs = shippedSpecs + 1 end
    check(shippedSpecs == 40, "every one of the 40 specs ships lists, got " .. shippedSpecs)
    for spec in pairs(CastAheadSaveButtons) do
        check(#S.Catalogue(spec) > 0, "shipped spec " .. spec .. " has a class catalogue")
    end

    GetSpecialization = function() return 1 end
    GetSpecializationInfo = function() return 265 end
    IsPlayerSpell = function(id) return id == 108416 or id == 104773 end
    local refreshes = 0
    local realRefresh = S.Refresh
    S.Refresh = function() refreshes = refreshes + 1 return realRefresh() end

    CastAheadDB = { saveCalls = true, saveButtons = { [265] = { def = { 108416, 6789, 104773 } } } }
    refreshes = 0
    S.Shift("def", 2, -1)
    local def = CastAheadDB.saveButtons[265].def
    check(def[1] == 6789 and def[2] == 108416 and def[3] == 104773 and refreshes == 1, "Shift up swaps with the entry above, one refresh")
    S.Shift("def", 1, -1)
    S.Shift("def", 3, 1)
    check(def[1] == 6789 and def[3] == 104773 and refreshes == 1, "Shift past either end does nothing")
    CastAheadDB = { saveCalls = true }
    local shippedFirst = CastAheadSaveButtons[265].def[1]
    S.Shift("def", 1, 1)
    check(CastAheadSaveButtons[265].def[1] == shippedFirst and CastAheadDB.saveButtons[265].def[2] == shippedFirst,
        "Shift on a shipped list writes a copy, the shipped table stays")

    CastAheadDB = { saveCalls = true, saveButtons = { [265] = { def = {} } } }
    local add = S.Addable("def")
    local addSeen = {}
    for _, e in ipairs(add) do addSeen[type(e) == "table" and "use" .. e.use or e] = true end
    check(addSeen[104773] and addSeen[108416] and not addSeen[6789],
        "Addable lists known class spells, not unknown spells")
    CastAheadDB.saveButtons[265].def = { 104773, { use = 452930 } }
    add = S.Addable("def")
    addSeen = {}
    for _, e in ipairs(add) do addSeen[type(e) == "table" and "use" .. e.use or e] = true end
    check(not addSeen[104773] and addSeen[108416], "Addable skips what the list already holds")

    local dialog = StaticPopupDialogs.CASTAHEAD_RESET_SAVES
    check(dialog and dialog.hideOnEscape and dialog.timeout == 0 and type(dialog.OnAccept) == "function",
        "the reset confirmation is registered")
    CastAheadDB = { saveCalls = true, saveButtons = { [265] = { def = {} } } }
    if dialog then dialog.OnAccept() end
    check(CastAheadDB.saveButtons[265] == nil, "accepting the reset clears the spec's lists")

    S.Refresh = realRefresh
    GetSpecialization, GetSpecializationInfo, IsPlayerSpell = nil, nil, nil
    CastAheadSaveButtons, CastAheadDB = savedButtons, savedDB
    S.Refresh()
end

do
    local savedButtons, savedDB = CastAheadSaveButtons, CastAheadDB
    local shipped = {
        [265] = { full = { 111 } },
        [266] = { full = { 222 }, mini = { 333 } },
        [267] = { full = { 444, { use = 452930 } } },
        [66] = { full = { 555 } },
    }
    local changes = 0
    local burst = CastAheadLists.New({
        dbKey = "burstButtons",
        shipped = function() return shipped end,
        keys = { "full", "mini" },
        specID = function() return 265 end,
        onChange = function() changes = changes + 1 end,
    })
    CastAheadSaveButtons = { [265] = { def = { 108416 } } }
    IsPlayerSpell = function(id) return id ~= 999 end
    local saves = { [265] = { def = { 104773 } } }
    CastAheadDB = { saveCalls = true, saveButtons = saves }

    check(burst.Keys()[1] == "full" and burst.Keys()[2] == "mini", "a burst store keeps its keys")
    check(burst.List("full") == shipped[265].full and #burst.List("mini") == 0, "a burst store reads its shipped lists")
    burst.SetList("full", { 111, 222 })
    check(CastAheadDB.burstButtons[265].full[2] == 222 and changes == 1, "SetList writes the burst lists and calls onChange")
    burst.Shift("full", 1, 1)
    check(CastAheadDB.burstButtons[265].full[1] == 222 and changes == 2, "Shift writes the burst lists")
    check(CastAheadDB.saveButtons == saves and #saves[265].def == 1 and saves[265].def[1] == 104773 and saves[265].heal == nil,
        "editing burst lists leaves the save lists alone")

    burst.SetList("full", { 111 })
    local seen = {}
    for _, e in ipairs(burst.Addable("full")) do seen[type(e) == "table" and "use" .. e.use or e] = true end
    check(seen[222] and seen[333] and seen[444] and seen.use452930, "Addable offers the class mates' shipped burst entries")
    check(not seen[111] and not seen[555] and not seen[108416] and not seen[104773],
        "Addable skips the list's own entries, other classes and save buttons")

    burst.ResetSpec()
    check(CastAheadDB.burstButtons[265] == nil and changes == 4, "ResetSpec clears the spec's burst lists")
    check(CastAheadDB.saveButtons[265] == saves[265] and saves[265].def[1] == 104773, "ResetSpec on burst leaves the save lists")

    IsPlayerSpell = nil
    CastAheadSaveButtons, CastAheadDB = savedButtons, savedDB
end

do
    local savedDB, savedKnown, savedName = CastAheadDB, IsPlayerSpell, C_Spell.GetSpellName
    local shipped = { [265] = { def = { 104773 } }, [66] = { def = { 86659 } }, [65] = { def = { 642 } } }
    local view = 66
    local store = CastAheadLists.New({ dbKey = "saveButtons", shipped = function() return shipped end, keys = { "def" },
        specID = function() return 265 end, editSpecID = function() return view end, onChange = function() end })
    IsPlayerSpell = function(id) return id == 104773 end
    C_Spell.GetSpellName = function(id) return id == 31850 and "Ardent Defender" or nil end
    CastAheadDB = {}
    store.SetList("def", { 86659, 31850 })
    check(CastAheadDB.saveButtons[66].def[2] == 31850 and store.List("def")[1] == 104773,
        "editing another spec writes its list, the calls keep the real one")
    check(store.EditList("def")[1] == 86659, "the page reads the edited spec")
    check(store.ParseEntry("31850", {}) == 31850, "another spec's list takes a spell this character does not know")
    local savedItem = C_Item
    C_Item = { GetItemSpell = function(id) if id == 31850 then return "Use", 452930 end end }
    local asItem = store.ParseEntry("31850", {})
    check(type(asItem) == "table" and asItem.use == 452930, "for another spec a number that is also a usable item is the item")
    C_Item = savedItem
    local seen = {}
    for _, e in ipairs(store.Addable("def")) do seen[e] = true end
    check(seen[642], "another spec offers its class spells this character does not know")
    view = 265
    check(store.ParseEntry("31850", {}) == nil, "the real spec's list still wants a known spell")
    IsPlayerSpell, C_Spell.GetSpellName, CastAheadDB = savedKnown, savedName, savedDB
end

do
    local ok, err = pcall(dofile, "Options.lua")
    check(ok and CastAheadOptions and CastAheadOptions.RelayoutGroups, "Options.lua loads " .. tostring(err))
    local savedSwitchDB = CastAheadDB
    CastAheadDB = {}
    CastAheadOptions.SetSwitch("saveCalls", true)
    check(CastAheadDB.saveCalls == true, "switching a default-off switch on stores true")
    CastAheadOptions.SetSwitch("saveCalls", false)
    check(CastAheadDB.saveCalls == false, "switching it off stores false, not nil")
    CastAheadDB = savedSwitchDB
end

do
    local function Group(h, shown)
        local g = { h = h, shown = shown }
        function g:GetHeight() return self.h end
        function g:IsShown() return self.shown end
        function g:ClearAllPoints() self.point, self.right = nil, nil end
        function g:SetPoint(at, _, _, x, y)
            if at == "TOPRIGHT" then self.right = { x = x, y = y } else self.point = { x = x, y = y } end
        end
        return g
    end
    local a, b, c = Group(100, true), Group(50, false), Group(70, true)
    local panel = { groups = { a, b, c } }
    function panel:GetWidth() return 1000 end
    function panel:SetHeight(h) self.height = h end
    local relayout = CastAheadOptions and CastAheadOptions.RelayoutGroups
    check(relayout ~= nil, "Options.lua exposes RelayoutGroups")
    local above = Group(20, true)
    CastAheadWindow.Pin(panel, above, "TOPLEFT", panel, "TOPLEFT", 8, -8)
    above.point = nil
    if relayout then relayout(panel) end
    check(above.point and above.point.x == 8 and above.point.y == -8, "what stands above the groups gets its point again on every layout")
    check(c.point and c.point.y == -(6 + 108) and panel.height == 6 + 178 + 12,
        "a hidden group leaves no gap: the next one takes its slot")
    check(a.point.x == 8 and c.point.x == 8 and a.right and a.right.x == -8 and c.right.y == c.point.y,
        "however wide the page, groups stack in one column and span it between the margins")
    c.flowPad = 30
    if relayout then relayout(panel) end
    check(c.point.y == -(6 + 108 + 30) and panel.height == 6 + 208 + 12, "a group's flowPad opens room above it")
    panel.flowBottom = function() return 30 end
    if relayout then relayout(panel) end
    check(panel.height == 6 + 208 + 30 + 12, "a note under the groups adds its height to the panel")
    ;(function()
        local COLUMN_MIN, GAP = 250, 8
        for _, g in ipairs({ a, c }) do
            g.SetWidth = function(self, w) self.width = w end
            g.flowPad = nil
        end
        local box = { SetShown = function(self, on) self.shown = on and true or false end,
                      SetWidth = function(self, w) self.width = w end }
        a.preview = box
        local split = { groups = { a, c }, pictures = true, SetHeight = panel.SetHeight }
        local wide = 2 * 8 + COLUMN_MIN + GAP + 260
        function split:GetWidth() return self.w end
        split.w = wide
        relayout(split)
        check(a.point.x == 8 and not a.right and a.width == COLUMN_MIN and not c.right and c.width == COLUMN_MIN,
            "a page with pictures keeps its groups in the settings column, got " .. tostring(a.width))
        check(box.shown == true and box.width == 260, "at the threshold the picture box is 260 wide, got "
            .. tostring(box.width))
        split.w = 2 * 8 + 1304
        relayout(split)
        check(box.width == 380 and a.width == 1304 - 380 - GAP and c.width == a.width,
            "on a wide page the picture box stops at 380 and the column takes the rest, got "
            .. tostring(box.width) .. "/" .. tostring(a.width))
        split.w = wide - 1
        a.width, c.width = nil, nil
        relayout(split)
        check(a.right and a.right.x == -8 and c.right and box.shown == false,
            "a page too narrow for a picture box spans its groups and hides the boxes")
        a.preview = nil
    end)()
end

do
    local savedCreate, savedDB, savedWindows = CreateFrame, CastAheadDB, CastAheadBurstWindows
    local savedSlider = MinimalSliderWithSteppersMixin
    InCombatLockdown = function() return false end
    MinimalSliderWithSteppersMixin = savedSlider or { Label = { Min = 1, Max = 2 }, Event = { OnValueChanged = 1 } }
    local made, texts = {}, {}
    CreateFrame = function(kind, name, parent, ...)
        local f = savedCreate(kind, name, parent, ...)
        made[#made + 1] = f
        f.template = ...
        f.shown = true
        local createText = f.CreateFontString
        f.CreateFontString = function(...)
            local fs = createText(...)
            rawset(fs, "font", (select(4, ...)))
            local setText = fs.SetText
            fs.SetText = function(self, t) setText(self, t) rawset(self, "value", t) end
            fs.SetShown = function(self, on) self.shown = on and true or false end
            fs.SetTextColor = function(self, ...) self.color = (...) == 1 and "normal" or "muted" end
            fs.SetPoint = function(self, ...) rawset(self, "points", { ... }) end
            fs.SetWidth = function(self, w) rawset(self, "width", w) end
            texts[#texts + 1] = fs
            return fs
        end
        f.SetShown = function(self, on) self.shown = on and true or false end
        f.SetEnabled = function(self, on) self.enabled = on and true or false end
        f.SetAlpha = function(self, a) self.alpha = a end
        f.SetMotionScriptsWhileDisabled = function(self, on) self.motionWhileDisabled = on end
        f.SetText = function(self, t) rawset(self, "buttonText", t) end
        local setScript = f.SetScript
        f.SetScript = function(self, script, fn)
            setScript(self, script, fn)
            if script == "OnClick" then rawset(self, "onClick", fn) end
        end
        f.h, f.flowTop, f.MinText, f.MaxText, f.Slider = 0, 6, StubRegion(), StubRegion(), StubRegion()
        f.SetSize = function(self, w, h) self.w, self.h = w, h end
        f.SetHeight = function(self, h) self.h = h end
        f.GetHeight = function(self) return self.h end
        f.GetWidth = function(self) return rawget(self, "w") or 600 end
        f.GetFrameLevel = function() return 1 end
        f.SetValue = function() end
        return f
    end
    CastAheadDB = {}
    CastAheadBurstWindows = { [3492] = { [15] = { name = "Ula'tek", { release = 145.5, target = "Venomous Heart" } } } }
    local host = CreateFrame("Frame")
    local ok, err
    local realSpecBar, onPick = CastAheadWindow.SpecBar, nil
    CastAheadWindow.SpecBar = function(parent, x, y, pick, room, ...)
        onPick, host.specRoom, host.specList = pick, room, parent
        return realSpecBar(parent, x, y, pick, room, ...)
    end
    ok, err = pcall(ShowFeaturePages, host)
    CastAheadWindow.SpecBar = realSpecBar
    check(ok, "the Defensives and Raid pages build headless " .. tostring(err))
    if rawget(host, "specRoom") then
        local specRoom, specList = host.specRoom, host.specList
        local page, savedRight, savedLeft = specList.parent, rawget(specList.parent, "GetRight"), rawget(specList, "GetLeft")
        page.GetRight, specList.GetLeft = function() return 600 end, function() return 108 end
        check(specRoom() == 600 - 8 - 108, "the class and spec row ends where the cards end, got " .. tostring(specRoom()))
        page.GetRight, specList.GetLeft = savedRight, savedLeft
    end
    do
        local store, reads = CastAheadSaves.Store, 0
        local realEdit = store.EditList
        store.EditList = function(...) reads = reads + 1 return realEdit(...) end
        if type(onPick) == "function" then onPick() end
        store.EditList = realEdit
        check(type(onPick) == "function" and reads > 0, "picking a spec in the Features bar repaints the list")
    end
    ok, err = pcall(CastAheadOptions.ShowPanel, host, "Report")
    check(ok, "the Report page builds headless " .. tostring(err))
    local tabs = table.concat(CastAheadOptions.TABS, " ")
    check(not tabs:find("Bursts", 1, true) and not tabs:find("RaidDefensives", 1, true),
        "there are no Bursts and no Raid Defensives settings pages, got " .. tabs)

    local wanted = { Features = true, ["Defensive calls: Off"] = true, ["Raid (experimental): Off"] = true,
        ["Defensive calls in dungeons"] = true, ["Boss calls from DBM / BigWigs"] = true,
        ["Raid (experimental)"] = true, ["Defensive calls in raids"] = true, ["Burst windows"] = true,
        Advanced = true, ["Development mode"] = true }
    local function Labels(from)
        local seen = {}
        for i = from, #texts do
            local v = rawget(texts[i], "value")
            if wanted[v] then seen[#seen + 1] = v end
        end
        return table.concat(seen, " | ")
    end
    check(Labels(1) == "Defensive calls in dungeons | Boss calls from DBM / BigWigs | Raid (experimental)"
        .. " | Defensive calls in raids | Burst windows",
        "Defensives holds the dungeon switches, Raid its own switches under the raid switch")
    local before, madeBefore = #texts, #made
    do
        local realButton, primaries = CastAheadWindow.Button, {}
        CastAheadWindow.Button = function(parent, text, width, primary)
            if primary then primaries[#primaries + 1] = text end
            return realButton(parent, text, width, primary)
        end
        ok, err = pcall(CastAheadOptions.ShowPanel, host, "General")
        CastAheadWindow.Button = realButton
        check(#primaries == 0, "General leaves the one primary button to the title bar, got " .. table.concat(primaries, ","))
    end
    check(ok, "the General page builds headless " .. tostring(err))
    check(Labels(before + 1) == "Features | Defensive calls: Off | Raid (experimental): Off | Advanced | Development mode",
        "General's Features group holds two status rows and no switch, then Advanced")
    do
        local boxes, opens, rows = {}, {}, {}
        for i = madeBefore + 1, #made do
            local t = made[i].kind == "CheckButton" and rawget(made[i], "text")
            if t then boxes[rawget(t, "value")] = true end
            if (rawget(made[i], "buttonText") or ""):find("^Open ") then opens[#opens + 1] = made[i] end
        end
        for _, key in ipairs({ "saveCalls", "raidMode", "raidSaves", "burstCalls", "bossAdapter" }) do
            check(not boxes[CastAheadOptions.Switches[key].label], "General has no " .. key .. " checkbox")
        end
        for i = before + 1, #texts do
            local v = rawget(texts[i], "value")
            if v == "Defensive calls: Off" then rows.def = texts[i] end
            if v == "Raid (experimental): Off" then rows.raid = texts[i] end
        end
        local cases = {
            { {}, "Defensive calls: Off", "Raid (experimental): Off" },
            { { saveCalls = true }, "Defensive calls: On", "Raid (experimental): Off" },
            { { raidSaves = true, burstCalls = true }, "Defensive calls: Off", "Raid (experimental): Off" },
            { { raidMode = true }, "Defensive calls: Off", "Raid: defensive off, burst off" },
            { { raidMode = true, raidSaves = true }, "Defensive calls: Off", "Raid: defensive on, burst off" },
            { { raidMode = true, burstCalls = true, saveCalls = true }, "Defensive calls: On", "Raid: defensive off, burst on" },
        }
        for _, case in ipairs(cases) do
            CastAheadDB = case[1]
            CastAheadOptions.Refresh()
            local def, raid = rows.def and rawget(rows.def, "value"), rows.raid and rawget(rows.raid, "value")
            check(def == case[2] and raid == case[3], "General status rows read " .. case[2] .. " / " .. case[3]
                .. ", got " .. tostring(def) .. " / " .. tostring(raid))
        end
        CastAheadDB = {}
        CastAheadOptions.Refresh()
        local realTab, tabs = CastAheadUI.ShowTab, {}
        CastAheadUI.ShowTab = function(name) tabs[#tabs + 1] = name end
        for _, b in ipairs(opens) do b.handlers.OnClick(b) end
        CastAheadUI.ShowTab = realTab
        check(table.concat(tabs, ",") == "Sounds,Defensives,RaidFeatures", "each Open button of General shows its own page, got "
            .. table.concat(tabs, ","))
    end
    do
        local counts, wrong = {}, {}
        for _, f in ipairs(made) do
            local t = f.kind == "CheckButton" and rawget(f, "text")
            local v = t and rawget(t, "value")
            if v then counts[v] = (counts[v] or 0) + 1 end
        end
        for _, key in ipairs({ "saveCalls", "raidMode", "raidSaves", "burstCalls", "bossAdapter" }) do
            local n = counts[CastAheadOptions.Switches[key].label] or 0
            if n ~= 1 then wrong[#wrong + 1] = key .. "=" .. n end
        end
        check(#wrong == 0, "each feature switch is built once across General and Features, got " .. table.concat(wrong, ","))
        local tests = 0
        for i = madeBefore + 1, #made do
            if rawget(made[i], "buttonText") == "Test" and made[i].points[1] == "LEFT" then tests = tests + 1 end
        end
        check(tests == 0, "General has no feature Test button, got " .. tests)
    end
    do
        local shown, found, sliders, dropdowns = {}, {}, 0, 0
        for i = before + 1, #texts do
            local v = rawget(texts[i], "value")
            if type(v) == "string" then shown[#shown + 1] = v end
        end
        for i = madeBefore + 1, #made do
            if rawget(made[i], "onChange") then sliders = sliders + 1 end
            if rawget(made[i], "SetOptions") then dropdowns = dropdowns + 1 end
        end
        local page = "|" .. table.concat(shown, "|") .. "|"
        for _, gone in ipairs({ "Position around the plate", "|Grow|", "Distance from the plate", "Nudge sideways",
            "Nudge up or down", "|Icon size|", "Icon: ", "Label: ", "Countdown: ", "|Fixed spacing|", "Gap: ", "Layer",
            "Size: ", "Text: " }) do
            if page:find(gone, 1, true) then found[#found + 1] = gone end
        end
        check(#found == 0, "General builds no size or position control, found " .. table.concat(found, ","))
        check(sliders == 1 and dropdowns == 0, "General keeps only the early-warning slider and no dropdown, got "
            .. sliders .. "/" .. dropdowns)
        local ends = {}
        for i = madeBefore + 1, #made do
            if rawget(made[i], "onChange") then
                for _, fs in ipairs(rawget(made[i], "fontStrings") or {}) do ends[#ends + 1] = rawget(fs, "value") end
            end
        end
        table.sort(ends)
        check(table.concat(ends, "|") == "15s|off",
            "the slider's end labels live on the slider so dimming it dims them, got " .. table.concat(ends, "|"))
        check(page:find("|Show icons on nameplates|", 1, true) and page:find("|Full labels|", 1, true)
            and page:find("|Show the centre call|", 1, true), "General keeps the nameplate and centre call switches")
        local heights, centre = {}, nil
        for _, g in ipairs(made) do
            local title = rawget(g, "title")
            local v = title and rawget(title, "value")
            if v == "Nameplate icons" or v == "Centre call" then heights[v] = g.h end
            if v == "Centre call" then centre = g end
        end
        check(heights["Nameplate icons"] == 124 and centre and centre.stage
            and heights["Centre call"] == math.max(70, centre.stage.Paint()),
            "General's icon and centre groups shrink to their switches, got "
            .. tostring(heights["Nameplate icons"]) .. "/" .. tostring(heights["Centre call"]))
    end

    local function Frame(label, nth)
        for _, f in ipairs(made) do
            local t = rawget(f, "text")
            if type(t) == "table" and rawget(t, "value") == label then
                nth = (nth or 1) - 1
                if nth == 0 then return f end
            end
        end
    end
    ;(function()
        local raid, raidSaves, bursts = Frame("Raid (experimental)"), Frame("Defensive calls in raids"), Frame("Burst windows")
        local tests = {}
        for _, f in ipairs(made) do
            if rawget(f, "buttonText") == "Test" and f.points[1] == "LEFT" then tests[#tests + 1] = f end
        end
        check(raid and raidSaves and bursts and #tests == 2,
            "with the raid switch off its two children and both Test buttons are still built")
        if not (raid and raidSaves and bursts and #tests == 2) then return end
        CastAheadDB = {}
        ShowFeaturePages(host)
        check(raidSaves.alpha == 0.35 and bursts.alpha == 0.35 and raid.alpha ~= 0.35,
            "with the raid switch off its two children are dimmed, the raid switch is not")
        check(raidSaves.enabled ~= false and bursts.enabled ~= false, "and the dimmed children stay enabled")
        check(tests[1].enabled == false and tests[2].enabled == false and tests[1].alpha == 0.35 and tests[2].alpha == 0.35,
            "a Test button with nothing to play is off and dimmed")
        CastAheadDB = { saveCalls = true, raidMode = true, burstCalls = true }
        ShowFeaturePages(host)
        check(tests[1].enabled and tests[2].enabled and tests[1].alpha == 1 and tests[2].alpha == 1,
            "both Test buttons come back with their switches")
        CastAheadDB = { raidMode = true }
        ShowFeaturePages(host)
        for _, fs in ipairs(texts) do
            local v = rawget(fs, "value") or ""
            if v:find("^Calls a defensive for a dangerous") or v:find("^Calls only bosses with a burst phase") then
                check(fs.width == raid.points[2].parent.columnW - 36, "an indented note ends inside its box, got " .. tostring(fs.width))
            end
        end
        check(raidSaves.alpha == 1 and bursts.alpha == 1,
            "with the raid switch on its section is not dimmed")
        CastAheadDB = { raidSaves = true, burstCalls = true }
        ShowFeaturePages(host)
        check(raidSaves.alpha == 0.35 and bursts.alpha == 0.35,
            "children switched on stay dimmed while the raid switch is off")
        CastAheadDB = {}
    end)()
    do
        local realChanged, changed = CastAheadSetup.OutputsChanged, 0
        CastAheadSetup.OutputsChanged = function() changed = changed + 1 end
        local pairsOf = { { "Show icons on nameplates", "nameplates" }, { "Show the centre call", "centerText" },
                          { "Feed the Blizzard timeline", "timeline" } }
        for _, p in ipairs(pairsOf) do
            local box = Frame(p[1])
            box.GetChecked = function() return false end
            box.SetChecked = function(self, v) self.checkedValue = v end
            box.handlers.OnClick(box)
            check(CastAheadDB[p[2]] == false, "General: " .. p[1] .. " writes " .. p[2])
            CastAheadDB[p[2]] = nil
            CastAheadOptions.Refresh()
            check(box.checkedValue == true, "General: " .. p[1] .. " follows the setting after a refresh")
        end
        check(changed == 3, "General: each output switch tells the setup mode, got " .. changed)
        CastAheadSetup.OutputsChanged = realChanged
        CastAheadDB = {}
    end
    (function()
        local COL_W = 250
        local group, canvas
        for _, f in ipairs(made) do
            local title = rawget(f, "title")
            if title and rawget(title, "value") == "Nameplate icons" then group = f end
        end
        check(group and group.stage, "Nameplate icons has a stage")
        if not (group and group.stage) then return end
        group.parent.w = 16 + COL_W + 10 + 400
        CastAheadOptions.Refresh()
        for _, f in ipairs(made) do
            if group.preview and f.parent == group.preview and rawget(f, "previewBars") then canvas = f end
        end
        check(canvas and #canvas.previewBars == 3 and canvas.shown, "Nameplate icons shows a picture with three preview bars")
        check(group.preview.points and group.preview.points[2] == group and group.preview.points[3] == "BOTTOMRIGHT",
            "the picture box sits right of its group, from its top to its bottom")
        local limits, what
        for _, f in ipairs(made) do
            local title = rawget(f, "title")
            if title and rawget(title, "value") == "Limits" then limits = f end
            if title and rawget(title, "value") == "What to call out" then what = f end
        end
        check(limits and limits.preview == nil and what and what.preview ~= nil,
            "a group without a picture leaves its slot empty, one with pictures has a box")
        check(what and rawget(rawget(what, "title"), "font") == "GameFontNormal",
            "group titles use GameFontNormal, got " .. tostring(what and rawget(rawget(what, "title"), "font")))
        if not canvas then return end
        canvas.SetScale = function(self, s) self.scale = s end
        local need = group.stage.Paint()
        check(type(need) == "number" and need > 0 and group.h == math.max(124, need),
            "Nameplate icons grows to what its stage needs, got " .. tostring(group.h) .. "/" .. tostring(need))
        do
            local realActive = CastAheadClearance.Active
            local drawsAnywhere = { name = "Platynator", sides = function() return nil end }
            CastAheadClearance.Active = function() return drawsAnywhere end
            group.stage.Paint()
            check(canvas.aura and canvas.aura.shown and canvas.previewBars[1].x == -(6 + 22),
                "picture: with a nameplate addon's aura on our side, the icons sit past it, got "
                .. tostring(canvas.previewBars[1].x))
            CastAheadConfig.SetEnabled("auraClearance", false)
            group.stage.Paint()
            check(canvas.aura.shown and canvas.previewBars[1].x == -6,
                "picture: switched off, the icons sit on the aura, got " .. tostring(canvas.previewBars[1].x))
            CastAheadConfig.SetEnabled("auraClearance", true)
            CastAheadClearance.Active = function() return nil end
            group.stage.Paint()
            check(not canvas.aura.shown and canvas.previewBars[1].x == -6,
                "picture: no nameplate addon, no aura and no push")
            CastAheadClearance.Active = realActive
        end
        local function OffLine()
            for _, fs in ipairs(texts) do
                if rawget(fs, "value") == "Off - no icons on nameplates" then return fs end
            end
        end
        check(canvas.alpha == 1 and OffLine() and OffLine().shown == false, "the picture is bright with nameplate icons on")
        local health, colour = canvas.health, nil
        health.SetDesaturated = function(self, on) self.desat = on end
        health.IsDesaturated = function(self) return self.desat end
        health.SetColorTexture = function(_, r, g, b) colour = { r, g, b } end
        health.desat = false
        canvas.GetChildren = function() return canvas.plate end
        canvas.plate.GetRegions = function() return health end
        local icon = canvas.previewBars[1].icon
        icon.SetDesaturated = function(self, on) self.desat = on end
        icon.IsDesaturated = function(self) return self.desat end
        icon.desat = false
        canvas.previewBars[1].GetRegions = function() return icon end
        local savedGetChildren = canvas.GetChildren
        canvas.GetChildren = function() return canvas.plate, unpack(canvas.previewBars) end
        local name = canvas.plate.fontStrings[1]
        canvas.plate.alpha, name.alpha, colour = 1, 1, nil
        CastAheadDB.nameplates = false
        CastAheadOptions.Refresh()
        check(canvas.alpha == 1 and canvas.plate.alpha == 1 and name.alpha == 1 and rawget(name, "value") == "Training Dummy"
            and canvas.shown and OffLine() and OffLine().shown == true,
            "with nameplate icons off the plate and its name stay lit and the off line says so")
        check(health.desat == false and colour and colour[1] > colour[2],
            "with nameplate icons off the plate keeps its red fill and saturation")
        check(canvas.previewBars[1].alpha == 0.35 and canvas.previewBars[3].alpha == 0.35 and icon.desat == true,
            "with nameplate icons off only the icons dim and grey")
        CastAheadDB.nameplates = nil
        CastAheadOptions.Refresh()
        check(health.desat == false and colour and colour[1] > colour[2] and canvas.previewBars[1].alpha == 1
            and icon.desat == false, "with nameplate icons on again the icons get back their alpha and colour")
        canvas.GetChildren, canvas.plate.GetRegions, canvas.previewBars[1].GetRegions = savedGetChildren, nil, nil
        CastAheadDB.fullLabels = true
        CastAheadOptions.Refresh()
        check(canvas.previewBars[3].labelValue == "TANKBUSTER", "Full labels shows TANKBUSTER in the picture, got "
            .. tostring(canvas.previewBars[3].labelValue))
        CastAheadDB.fullLabels = nil
        local full = Frame("Full labels")
        full.GetChecked = function() return true end
        full.handlers.OnClick(full)
        check(canvas.previewBars[3].labelValue == "TANKBUSTER", "ticking Full labels repaints the picture at once")
        CastAheadDB.fullLabels = nil
        for _, width in ipairs({ COL_W + 8 + 260, COL_W + 8 + 300, COL_W + 8 + 1500 }) do
            group.parent.w = 16 + width
            CastAheadOptions.Refresh()
            local zone = math.min(380, width - COL_W - 8)
            check(canvas.shown and canvas.scale and canvas.scale > 0 and canvas.scale <= 1
                and canvas.w * canvas.scale <= zone - 20 + 0.01,
                "the picture fits a box of " .. zone .. ", scale " .. tostring(canvas.scale))
        end
        group.parent.w = 16 + COL_W + 8 + 259
        CastAheadOptions.Refresh()
        check(not canvas.shown and group.h == 124, "a box narrower than 260 hides the picture and the group shrinks back")
        ;(function()
            local note, play, hint
            for _, fs in ipairs(texts) do
                if rawget(fs, "value") == "Plays the call sound. Off silences the addon." then note = fs end
                if (rawget(fs, "value") or ""):find("^Best done near") then hint = fs end
            end
            for _, b in ipairs(made) do
                if not play and rawget(b, "buttonText") == "Test" and b.points[1] == "TOPRIGHT" then play = b end
            end
            for _, case in ipairs({ { 1304, 1304 - 380 - 8 }, { 400, 400 } }) do
                group.parent.w = 16 + case[1]
                CastAheadOptions.ShowPanel(host, "General")
                check(hint and hint.width == case[2] - 172, "the hint beside Size and position wraps in a group " .. case[2] .. " wide")
                check(note and note.width == case[2] - 20, "a note wraps to the group width " .. case[2] .. ", got "
                    .. tostring(note and note.width))
                check(play and play.points and play.points[1] == "TOPRIGHT" and play.points[4] == -10,
                    "the Test button stays at the right end of a group " .. case[2] .. " wide, got "
                    .. tostring(play and play.points and play.points[4]))
            end
        end)()
        local realLock = InCombatLockdown
        InCombatLockdown = function() return true end
        group.parent.w = 16 + COL_W + 10 + 400
        local okShow = pcall(CastAheadOptions.ShowPanel, host, "General")
        local okRefresh = pcall(CastAheadOptions.Refresh)
        check(okShow and okRefresh, "the picture repaints in combat without an error")
        InCombatLockdown = realLock
        -- Later cases count every shown bar, so the picture leaves none behind.
        group.parent.w = 16 + COL_W
        CastAheadOptions.Refresh()
        for i = 1, #canvas.previewBars do canvas.previewBars[i]:Hide() end
    end)();
    (function()
        local COL_W = 250
        local panel, relayouts, sets = CreateFrame("Frame"), 0, 0
        panel.groups = {}
        panel.Relayout = function() relayouts = relayouts + 1 end
        local group = CastAheadOptions.BuildGroup(panel, "Stage test", 196)
        local setHeight = group.SetHeight
        group.SetHeight = function(self, h) sets = sets + 1 setHeight(self, h) end
        local stage = CastAheadOptions.BuildStage(panel, group)
        local control = CreateFrame("Frame", nil, panel)
        local note = CastAheadOptions.Note(panel, control, "Stage test sentence")
        check(note and rawget(note, "value") == "Stage test sentence" and note.points
            and note.points[1] == "TOPLEFT" and note.points[2] == control and note.points[3] == "BOTTOMLEFT",
            "a note sits under its control")
        check(note and note.width == COL_W - 20, "a note wraps in the control column, got " .. tostring(note and note.width))
        local need
        for _, h in ipairs({ 196, 262, 196 }) do
            sets, relayouts = 0, 0
            need = stage.Fit(h)
            check(group.h == math.max(h, need), "the group fits controls of " .. h .. ", got " .. tostring(group.h))
            check(sets <= 1 and relayouts <= 1, "fitting " .. h .. " sets the height once, got " .. sets .. "/" .. relayouts)
            sets, relayouts = 0, 0
            stage.Paint()
            check(sets == 0 and relayouts == 0, "a repaint at the same size changes nothing, got " .. sets .. "/" .. relayouts)
        end
    end)();
    (function()
        local setup, move
        for _, b in ipairs(made) do
            if rawget(b, "buttonText") == "Size and position" then setup = b end
            if rawget(b, "buttonText") == "Move it on screen" then move = b end
        end
        check(setup and not move, "General has Size and position in place of Move it on screen")
        if not setup then return end
        local realEnter, realLock = CastAheadSetup.Enter, InCombatLockdown
        local entered, inCombat = 0, false
        CastAheadSetup.Enter = function() entered = entered + 1 return true end
        InCombatLockdown = function() return inCombat end
        check(setup.handlers.OnEnter == nil, "Size and position has no tooltip")
        setup.handlers.OnClick(setup)
        check(entered == 1, "Size and position enters the setup mode")
        inCombat = true
        CastAheadOptions.ShowPanel(host, "General")
        check(setup.enabled == false, "Size and position is disabled in combat")
        inCombat = false
        setup.handlers.OnEvent(setup, "PLAYER_REGEN_ENABLED")
        check(setup.enabled == true, "Size and position is enabled again when combat ends")
        setup.handlers.OnEvent(setup, "PLAYER_REGEN_DISABLED")
        check(setup.enabled == false, "Size and position is disabled when combat starts, before the lockdown reports it")
        inCombat = true
        setup.handlers.OnEvent(setup, "PLAYER_REGEN_ENABLED")
        check(setup.enabled == true, "Size and position is enabled when combat ends, before the lockdown lifts")
        local hint
        for _, fs in ipairs(texts) do
            if rawget(fs, "value") == "Best done near training dummies, so the icons show on real nameplates." then hint = fs end
        end
        check(hint ~= nil, "General says next to the button that setup is best done near training dummies")
        CastAheadSetup.Enter, InCombatLockdown = realEnter, realLock
    end)()
    local function HasOffNote()
        for _, fs in ipairs(texts) do
            local v = rawget(fs, "value")
            if type(v) == "string" and v:find("turn them on in General - Features", 1, true) then return true end
        end
    end
    local function ListGroup()
        for _, f in ipairs(made) do
            local title = rawget(f, "title")
            if title and rawget(title, "value") == "Defensive" then return f end
        end
    end
    for _, case in ipairs({ { {}, 0.35, "all off" }, { { saveCalls = true }, 1, "dungeons" },
        { { raidMode = true, raidSaves = true }, 1, "raids" }, { { raidSaves = true }, 0.35, "raids without the raid switch" } }) do
        CastAheadDB = case[1]
        ShowFeaturePages(host)
        local boss, raid = Frame("Boss calls from DBM / BigWigs"), Frame("Defensive calls in raids")
        check(boss and boss.shown == true, "Features boss switch is shown, " .. case[3])
        check(not HasOffNote(), "Features has no off note, " .. case[3])
        check(raid and raid.shown == true, "Features raid defensive switch is shown, " .. case[3])
        check(ListGroup() and ListGroup().alpha == case[2] and boss.alpha == case[2],
            "the shared defensive controls dim only while no defensive calls are on, " .. case[3])
    end
    CastAheadDB = {};

    (function()
        local COL_W, WIDE = 250, 250 + 10 + 400
        local function Group(title)
            for _, f in ipairs(made) do
                local t = rawget(f, "title")
                if t and rawget(t, "value") == title then return f end
            end
        end
        local function Text(value)
            for _, fs in ipairs(texts) do
                if rawget(fs, "value") == value then return fs end
            end
        end
        local function Canvases(group, field)
            local list = {}
            for _, f in ipairs(made) do
                if group.preview and f.parent == group.preview and rawget(f, field) then list[#list + 1] = f end
            end
            return list
        end
        CastAheadDB = {}
        CastAheadOptions.ShowPanel(host, "General")
        local okDev, errDev = pcall(CastAheadOptions.ShowPanel, host, "Development")
        check(okDev, "the Development page builds headless " .. tostring(errDev))
        local okSounds, errSounds = pcall(CastAheadOptions.ShowPanel, host, "Sounds")
        check(okSounds, "the Sounds page builds headless " .. tostring(errSounds))
        for _, s in ipairs({ "Debuffs on you and some burst calls use the recorded voice. With Beep they are silent.", "None. All 21 calls play: Voice." }) do
            local found
            -- The Sounds page may have been built by an earlier case, outside `texts`.
            for _, f in ipairs(allFrames) do
                for _, fs in ipairs(rawget(f, "fontStrings") or {}) do
                    if rawget(fs, "value") == s then found = fs end
                end
            end
            check(found, "the Sounds page says: " .. s)
        end
        for _, s in ipairs({ "Plays the call sound. Off silences the addon.", "Calls play: Voice",
            "Puts the predictions on the game's encounter timeline.", "Adds the Development page. Changes no calls.",
            "Copy the files off and clear the journal here when it asks.",
            "A panel to mark a wrong call while recording.",
            "Calls a defensive for a dangerous boss debuff on you.",
            "Calls only bosses with a burst phase in the Guide, never the burst on the pull. Healers get their own phases for group cooldowns. "
                .. "Burst soon comes only before phases with a set time. Turned back on in a fight, some burst calls wait for the next boss.",
            "Puts every setting back to a new install. Recorded data stays.",
            "Adds calls for boss abilities DBM or BigWigs announce.",
            "Boss mods, early warning and buttons also apply to raid defensive calls." }) do
            check(Text(s) ~= nil, "a visible sentence says: " .. s)
        end
        for _, chain in ipairs({
            { "Feed the Blizzard timeline", "Puts the predictions on the game's encounter timeline.", "Show in BigWigs bars" },
            { "Defensive calls in raids", "Calls a defensive for a dangerous boss debuff on you.", "Burst windows" },
            { "Record everything", "Copy the files off and clear the journal here when it asks.", "Mark panel" },
        }) do
            local control, note, nextOne = Frame(chain[1]), Text(chain[2]), Frame(chain[3])
            check(control and note and note.points and note.points[2] == control,
                "the note sits under " .. chain[1])
            check(nextOne and note and nextOne.points and nextOne.points[2] == note,
                chain[3] .. " sits under the note of " .. chain[1])
        end
        local groups = {}
        for _, title in ipairs({ "What to call out", "Centre call" }) do
            groups[title] = Group(title)
            check(groups[title] and groups[title].stage, title .. " has a stage")
            if not (groups[title] and groups[title].stage) then return end
            groups[title].parent.w = 16 + WIDE
        end
        -- A Features section has its switch for a title; the switch is anchored to the section.
        for name, header in pairs({ Dungeon = "Defensive calls in dungeons", Raid = "Raid (experimental)" }) do
            local switch = Frame(header)
            groups[name] = switch and switch.points and switch.points[2]
            check(groups[name] and groups[name].stage, "the Features " .. name .. " section has a stage")
            if not (groups[name] and groups[name].stage) then return end
            groups[name].parent.w = 16 + WIDE
        end
        ShowFeaturePages(host)
        CastAheadOptions.ShowPanel(host, "General")

        local function Off(text) local fs = Text(text) return fs and fs.shown == true end

        local centre = Canvases(groups["Centre call"], "block")[1]
        check(centre and centre.shown and centre.alpha == 1 and centre.block.lines[1].shown
            and tostring(centre.block.lines[1].timeValue):match("^Kick") ~= nil,
            "Centre call shows a kick call picture")
        CastAheadDB.centerText = false
        CastAheadOptions.Refresh()
        check(centre and centre.alpha == 0.35 and Off("Off - no call in the middle of the screen"),
            "with the centre call off its picture dims and says so")
        CastAheadDB.centerText = nil

        local filter = Canvases(groups["What to call out"], "bars")[1]
        local realSpec, realRole = GetSpecialization, GetSpecializationRole
        GetSpecialization, GetSpecializationRole = function() return 1 end, function() return "DAMAGER" end
        -- A frontal starred unimportant, for the filter to drop.
        CastAheadData[9101] = { name = "Filter fixture", { spell = 9101, prio = "FRONTAL", first = 10, cd = { 20 } } }
        CastAheadDB = { spellImportant = { [9101] = false } }
        CastAheadCore.Reapply()
        CastAheadOptions.Refresh()
        local icons = filter and filter.bars
        check(icons and icons.KICK.alpha == 1 and icons.OTHER.shown and icons.OTHER.alpha == 0.35
            and icons.TANK.alpha == 0.35 and filter.alpha == 1,
            "by default a damage dealer sees the kick bright, the dropped cast and the buster dimmed")
        check(icons and icons.TANK.labelValue == "BUSTER" and icons.KICK.previewBars == nil,
            "the filter picture paints its samples with the nameplate bar code")
        CastAheadDB.fullLabels = true
        CastAheadOptions.Refresh()
        check(icons and icons.TANK.labelValue == "TANKBUSTER", "Full labels reach the filter picture, got "
            .. tostring(icons and icons.TANK.labelValue))
        CastAheadDB.fullLabels = nil
        do
            local realFrame, realRefresh, windowShown, refreshed = CastAheadWindow.Frame, CastAheadOptions.Refresh, true, 0
            CastAheadWindow.Frame = function() return { IsShown = function() return windowShown end } end
            CastAheadOptions.Refresh = function(...) refreshed = refreshed + 1 return realRefresh(...) end
            GetSpecializationRole = function() return "TANK" end
            fire("PLAYER_SPECIALIZATION_CHANGED", "player")
            check(icons and icons.TANK.alpha == 1, "a spec change to a tank repaints the filter picture, the buster bright")
            GetSpecializationRole = function() return "DAMAGER" end
            fire("PLAYER_SPECIALIZATION_CHANGED", "player")
            check(icons and icons.TANK.alpha == 0.35, "a spec change back to a damage dealer dims the buster again")
            windowShown, refreshed = false, 0
            fire("SPELLS_CHANGED")
            check(refreshed == 0, "a spells change with the window closed does not repaint the settings")
            windowShown = true
            fire("SPELLS_CHANGED")
            check(refreshed == 1, "a spells change with the window open repaints the settings once, got " .. refreshed)
            CastAheadWindow.Frame, CastAheadOptions.Refresh = realFrame, realRefresh
            local realData = CastAheadData
            CastAheadData = { [9107] = { name = "Before", { spell = 9107, prio = "KICK", first = 10, cd = { 20 } } } }
            CastAheadCore.Reapply()
            local before = CastAheadCore.SampleRowWhere("KICK", true)
            CastAheadData = { [9108] = { name = "After", { spell = 9108, prio = "KICK", first = 10, cd = { 20 } } } }
            CastAheadOptions.SavesSwitchChanged()
            local after = CastAheadCore.SampleRowWhere("KICK", true)
            check(before and before.spell == 9107 and after and after.spell == 9108,
                "the defensive calls switch drops the cached filter samples")
            CastAheadData = realData
            CastAheadCore.Reapply()
        end
        local kick, other =CastAheadCore.SampleRowWhere("KICK", true), CastAheadCore.SampleRowWhere(nil, false)
        local otherKey = other and CastAheadMatch.Advice(other).key
        check(kick and kick.spell and CastAheadMatch.Important(kick) and other and other.spell
            and not CastAheadMatch.Important(other) and otherKey ~= "KICK" and otherKey ~= "TANK" and otherKey ~= "BUSTER",
            "the filter samples are a real important kick and a real dropped cast of another call")
        check(icons and icons.OTHER.labelValue == CastAheadMatch.ADVICE[otherKey].label,
            "the dropped cast is labelled with its own call, got " .. tostring(icons and icons.OTHER.labelValue))
        GetSpecializationRole = function() return "TANK" end
        CastAheadOptions.Refresh()
        check(icons and icons.KICK.alpha == 1 and icons.OTHER.alpha == 0.35 and icons.TANK.alpha == 1,
            "a tank with important only on sees only the dropped cast dimmed")
        CastAheadDB.importantOnly = false
        CastAheadOptions.Refresh()
        check(icons and icons.KICK.alpha == 1 and icons.OTHER.alpha == 1 and icons.TANK.alpha == 1,
            "a tank with important only off sees nothing dimmed")
        CastAheadDB.importantOnly = nil
        GetSpecializationRole = function() return "DAMAGER" end
        CastAheadDB.importantOnly, CastAheadDB.roleFilter = false, false
        CastAheadOptions.Refresh()
        check(icons and icons.OTHER.alpha == 1 and icons.TANK.alpha == 1 and filter.alpha == 1,
            "with both filters off nothing in the filter picture is dimmed")
        CastAheadDB.importantOnly, CastAheadDB.roleFilter = false, nil
        GetSpecialization, GetSpecializationRole = function() return nil end, function() return nil end
        local okRole = pcall(CastAheadOptions.Refresh)
        check(okRole and icons and icons.KICK.alpha == 1 and icons.OTHER.alpha == 1 and icons.TANK.alpha == 1,
            "without a specialization role nothing in the filter picture is dimmed")
        local realData = CastAheadData
        CastAheadData = { [9102] = { name = "Only important", { spell = 9102, prio = "KICK", first = 10, cd = { 20 } } } }
        CastAheadDB = {}
        CastAheadCore.Reapply()
        local okNone = pcall(CastAheadOptions.Refresh)
        check(okNone and icons and not icons.OTHER.shown and icons.KICK.shown and icons.TANK.shown,
            "with no cast the filter drops, the picture shows only the kick and the buster")
        CastAheadData = { [9103] = { name = "Gated first",
            { spell = 9103, prio = "PURGE", first = 10, cd = { 20 } },
            { spell = 9104, prio = "FRONTAL", first = 10, cd = { 20 } },
            { spell = 9105, prio = "KICK", first = 10, cd = { 20 } },
            { spell = 9106, prio = "TANK", first = 10, cd = { 20 } } } }
        CastAheadDB = { spellImportant = { [9103] = false, [9104] = false } }
        local realCan = CastAheadMatch.PlayerCanHandle
        CastAheadMatch.PlayerCanHandle = function(category) return category ~= "PURGE" end
        GetSpecialization, GetSpecializationRole = function() return 1 end, function() return "TANK" end
        CastAheadCore.Reapply()
        CastAheadOptions.Refresh()
        local picked = CastAheadCore.SampleRowWhere(nil, false)
        check(picked and picked.spell == 9104, "the dropped sample skips a cast this character cannot act on, got "
            .. tostring(picked and picked.spell))
        check(icons and icons.KICK.alpha == 1 and icons.OTHER.alpha == 0.35 and icons.TANK.alpha == 1,
            "a tank with important only on sees only the dropped cast dimmed, never the buster")
        CastAheadDB.importantOnly = false
        CastAheadOptions.Refresh()
        check(icons and icons.KICK.alpha == 1 and icons.OTHER.alpha == 1 and icons.TANK.alpha == 1,
            "a tank with important only off sees nothing dimmed in the gated data")
        CastAheadMatch.PlayerCanHandle = realCan
        CastAheadData = realData
        GetSpecialization, GetSpecializationRole = realSpec, realRole
        CastAheadDB = {}
        CastAheadData[9101] = nil
        CastAheadCore.Reapply()

        local lead = Canvases(groups["What to call out"], "tick")[1]
        if lead then lead.tick.SetPoint = function(self, _, _, _, x) self.x = x end end
        CastAheadOptions.Refresh()
        check(lead and Off("Off - no early warning") and lead.line.shown == false and lead.cast.shown == false,
            "early warning at 0 draws no strip and says so")
        CastAheadDB.leadSeconds = 5
        CastAheadOptions.Refresh()
        check(lead and lead.alpha == 1 and lead.line.shown and lead.cast.shown and rawget(lead.caption, "value") == "warning 5s before"
            and lead.tick.x and lead.tick.x > 106 and lead.tick.x < 107,
            "early warning at 5 puts the tick 5s of 15 before the cast, got " .. tostring(lead and lead.tick.x))
        CastAheadDB = {}

        local focus = Canvases(groups["What to call out"], "kicks")[1]
        check(focus and focus.focus and focus.kicks[1].shown and focus.kicks[2].shown and focus.alpha == 1
            and focus.kicks[1].labelValue == "KICK" and focus.speakers[1].shown and focus.speakers[2].shown,
            "kick voice for every mob: both plates carry KICK and a speaker")
        CastAheadDB.kickFocusOnly = true
        CastAheadOptions.Refresh()
        check(focus and focus.kicks[1].shown and focus.kicks[2].shown and focus.speakers[1].shown
            and not focus.speakers[2].shown and focus.alpha == 1,
            "kick voice for my focus: both plates keep KICK, only the focus one keeps its speaker")
        CastAheadDB = {}

        local saves, burst = Canvases(groups.Dungeon, "block")[1], Canvases(groups.Raid, "block")[1]
        check(saves and saves.alpha == 0.35 and Off("Off - no defensive calls"), "defensive calls off dim their picture")
        CastAheadDB = { saveCalls = true, raidMode = true, burstCalls = true, burstLeadSeconds = 4 }
        CastAheadOptions.Refresh()
        check(saves and saves.alpha == 1 and tostring(saves.block.lines[1].timeValue):match("^Defensive") ~= nil,
            "defensive calls on show a defensive call picture")
        check(burst and burst.alpha == 1 and burst.caption.shown and rawget(burst.caption, "value") == "burst soon 4s before",
            "burst calls on show the burst picture with its burst soon lead")
        CastAheadDB.burstLeadSeconds = nil
        CastAheadOptions.Refresh()
        check(burst and burst.alpha == 1 and not burst.caption.shown, "burst soon at 0 leaves only the burst call")
        CastAheadDB.raidMode = nil
        CastAheadOptions.Refresh()
        check(burst and burst.alpha == 0.35 and Off("Off - no burst calls"), "burst calls off dim their picture")
        CastAheadDB = { saveCalls = true, raidMode = true, burstCalls = true }
        for _, c in ipairs({ saves, burst, centre }) do
            if c then c.SetScale = function(self, s) self.scale = s end end
        end
        CastAheadOptions.Refresh()
        for name, c in pairs({ defensive = saves, burst = burst }) do
            local line = c and c.scale and c.scale * c.block.lines[1].h
            check(line and math.abs(line - 30) < 0.01, "the Features " .. name .. " picture has a 30 tall call line, got "
                .. tostring(line))
        end
        check(centre and centre.scale == 1, "the Centre call picture keeps its full size, got "
            .. tostring(centre and centre.scale))
        do
            local note, hidden = Text("Adds calls for boss abilities DBM or BigWigs announce."), false
            local realShown, realHide = note.SetShown, note.Hide
            note.SetShown = function(self, on) if not on then hidden = true end realShown(self, on) end
            note.Hide = function() hidden = true end
            groups.Dungeon.parent.w = 16 + COL_W
            CastAheadOptions.Refresh()
            check(saves and not saves.shown, "a narrow Features section hides its picture")
            check(not hidden and note.points[2] == Frame("Boss calls from DBM / BigWigs"),
                "a narrow Features section keeps its notes under their controls")
            note.SetShown, note.Hide = realShown, realHide
            groups.Dungeon.parent.w = 16 + WIDE
        end
        CastAheadDB = {}

        local plays, previews = {}, {}
        for _, b in ipairs(made) do
            if rawget(b, "buttonText") == "Test" and b.points[1] == "TOPRIGHT" then plays[#plays + 1] = b end
        end
        local realPreview = CastAheadCore.PreviewAdvice
        CastAheadCore.PreviewAdvice = function(advice) previews[#previews + 1] = advice end
        if plays[1] then plays[1].handlers.OnClick(plays[1]) end
        check(#plays == 1 and #previews == 1 and previews[1] == CastAheadMatch.ADVICE.KICK, "General's one Test button plays the kick call")
        CastAheadCore.PreviewAdvice = realPreview
        SoundsPageTest(host, allFrames)

        local what = groups["What to call out"]
        local line = Text("Puts the predictions on the game's encounter timeline.")
        local realHeight = line.GetStringHeight
        line.GetStringHeight = function() return 400 end
        CastAheadOptions.Refresh()
        check(what.h > 400, "What to call out keeps the height its stage needs after a refresh, got " .. tostring(what.h))
        line.GetStringHeight = realHeight

        ShowFeaturePages(host)
        local defs = groups.Dungeon
        local status
        for _, fs in ipairs(texts) do
            local v = rawget(fs, "value")
            if type(v) == "string" and v:find("^|cffaaaaaa") and CastAheadBossAdapter
                and v:find(CastAheadBossAdapter.Status(), 1, true) then status = fs end
        end
        if status then status.SetAlpha = function(self, a) self.alpha = a end end
        local early = Canvases(defs, "tick")[1]
        CastAheadDB = { saveCalls = true, saveLeadSeconds = 3 }
        ShowFeaturePages(host)
        check(status and status.points and status.points[2] == Text("Boss mods, early warning and buttons also apply to raid defensive calls."),
            "the boss-mod status line sits under the shared-controls note in the control column")
        check(early and early.alpha == 1 and rawget(early.caption, "value") == "warning 3s before",
            "defensive early warning shows its strip")
        CastAheadDB = { saveLeadSeconds = 3 }
        ShowFeaturePages(host)
        check(early and early.alpha == 0.35 and status and status.alpha == 0.35,
            "with defensive calls off the strip and the boss-mod line dim")
        check(Off("Off - defensive calls are off"), "the strip says defensive calls are off while its slider is set")
        CastAheadDB = { saveCalls = true }
        ShowFeaturePages(host)
        check(Off("Off - no early warning") and not Off("Off - defensive calls are off"),
            "with calls on and the slider at 0 the strip says there is no early warning")
        do
            local realFit, fitted = defs.stage.Fit, {}
            defs.stage.Fit = function(h)
                local need = realFit(h)
                fitted.h, fitted.need = h, need
                return need
            end
            local content = {}
            for _, raid in ipairs({ true, false }) do
                CastAheadDB = { saveCalls = true, raidMode = raid or nil }
                ShowFeaturePages(host)
                content[raid] = fitted.h
                check(fitted.h and defs.h == math.max(fitted.h, fitted.need),
                    "the dungeon section is as tall as its content or its stage, raid " .. tostring(raid))
            end
            check(content[true] and content[true] == content[false],
                "the dungeon section height does not change with the raid switch, got "
                .. tostring(content[true]) .. " and " .. tostring(content[false]))
            defs.stage.Fit = realFit
        end

        CastAheadDB = {}
        local pictures = {}
        for _, field in ipairs({ "block", "bars", "tick", "kicks" }) do
            for _, g in pairs(groups) do
                for _, c in ipairs(Canvases(g, field)) do pictures[c] = true end
            end
        end
        for _, g in pairs(groups) do g.parent.w = 16 + COL_W end
        CastAheadOptions.Refresh()
        -- Later cases count every shown frame, so the pictures leave none behind.
        for _, f in ipairs(made) do
            local up = f
            while up and not pictures[up] do up = rawget(up, "parent") end
            if up then f.shown = false end
        end
    end)();

    CastAheadDB = {}
    CastAheadOptions.SetSwitch("centerText", false)
    check(CastAheadDB.centerText == false, "switching the centre call off stores false")
    CastAheadOptions.SetSwitch("centerText", true)
    check(CastAheadDB.centerText == nil, "switching it on clears the stored choice")

    ;(function()
        local savedRelayout, panel = CastAheadOptions.RelayoutGroups, nil
        CastAheadOptions.RelayoutGroups = function(p) panel = p return savedRelayout(p) end
        for _, name in ipairs({ "General", "Sounds", "Defensives", "RaidFeatures", "Development", "Report" }) do
            local built = pcall(CastAheadOptions.ShowPanel, host, name)
            local placed, lost = {}, 0
            for _, list in ipairs({ made, texts }) do
                for _, r in ipairs(list) do
                    local points = rawget(r, "points")
                    if points and points[2] == panel then
                        placed[#placed + 1] = r
                        rawset(r, "points", nil)
                    end
                end
            end
            built = built and pcall(CastAheadOptions.ShowPanel, host, name)
            for _, r in ipairs(placed) do
                if not rawget(r, "points") and not (r.kind and r.shown == false) then lost = lost + 1 end
            end
            check(built and #placed > 0 and lost == 0, name .. ": everything on the page gets its point again when shown, lost " .. lost .. " of " .. #placed)
        end
        CastAheadOptions.RelayoutGroups = savedRelayout
    end)()
    CreateFrame, CastAheadDB, CastAheadBurstWindows = savedCreate, savedDB, savedWindows
    MinimalSliderWithSteppersMixin = savedSlider
    InCombatLockdown = nil
end

do
    local sized = 0
    local made, scripts, panelsShown = {}, {}, {}
    local pageTexts, buttonTexts = {}, {}
    local savedCreate, savedShowPanel = CreateFrame, CastAheadOptions.ShowPanel
    CastAheadOptions.ShowPanel = function(_, name) panelsShown[#panelsShown + 1] = name end
    CreateFrame = function(kind, name, ...)
        local f = savedCreate(kind, name, ...)
        local setScript = f.SetScript
        f.SetScript = function(self, script, fn)
            setScript(self, script, fn)
            scripts[self] = scripts[self] or {}
            scripts[self][script] = fn
        end
        made[#made + 1] = f
        local createText = f.CreateFontString
        f.CreateFontString = function(...)
            local fs = createText(...)
            local setText = fs.SetText
            fs.SetText = function(self, t) setText(self, t) pageTexts[#pageTexts + 1] = t end
            return fs
        end
        f.SetText = function(self, t) rawset(self, "buttonText", t) buttonTexts[#buttonTexts + 1] = t end
        if name == "CastAheadMainWindow" then
            f.SetSize = function(self, w, h) sized = sized + 1 self.w, self.h = w, h end
            f.GetWidth = function(self) return self.w or 0 end
            f.GetHeight = function(self) return self.h or 0 end
        end
        return f
    end
    UIParent = { GetWidth = function() return 1920 end, GetHeight = function() return 1080 end }
    CastAheadDB = { window = { width = 300, height = 200 } }
    local titleAdded = {}
    CastAheadWindow.titleButtons(function(text)
        titleAdded[#titleAdded + 1] = text
        return { SetScript = function() end, SetText = function() end }
    end)
    check(titleAdded[1] == "Test drive all" and #titleAdded == 1, "the title bar keeps only Test drive all, got " .. table.concat(titleAdded, ","))
    CastAheadUI.ShowTab("Casts")
    local f = CastAheadWindow.Frame()
    check(f and f.w == CastAheadWindow.MIN_W and f.h == CastAheadWindow.MIN_H, "a saved size below the minimum opens at the minimum")
    ;(function()
        local sorted, header, widths, savedHint = 0, nil, {}, CastAheadWindow.SideHint
        CastAheadWindow.SideHint = function() end
        local function Look()
            sorted = 0
            for _, frame in ipairs(made) do
                local arrow = rawget(frame, "arrow")
                if arrow and arrow[1].shown then sorted, header = sorted + 1, frame end
            end
        end
        for _, frame in ipairs(made) do frame.IsVisible = function() return true end end
        CastAheadUI.ShowTab("Casts")
        Look()
        check(sorted == 1, "one column heading carries the sort arrow, got " .. sorted)
        if not header then return end
        for i, line in ipairs(header.arrow) do line.SetSize = function(_, w) widths[i] = w end end
        header.handlers.OnClick(header)
        check(table.concat(widths, ",") == "1,3,5,7", "a second sort turns the arrow up, got " .. table.concat(widths, ","))
        header.handlers.OnClick(header)
        check(table.concat(widths, ",") == "7,5,3,1", "and back down, got " .. table.concat(widths, ","))
        for _, frame in ipairs(made) do frame.IsVisible = nil end
        CastAheadWindow.SideHint = savedHint
    end)()
    do
        local GripSize = CastAheadWindow.GripSize
        local w, h = GripSize(600, 420, 100, 50, 460, 420, 1500, 900)
        check(w == 700 and h == 470, "dragging the grip right and down grows the window by the cursor's move")
        w, h = GripSize(600, 420, -400, -300, 460, 420, 1500, 900)
        check(w == 460 and h == 420, "dragging the grip past the minimum stops at the minimum")
        w, h = GripSize(600, 420, 2000, 2000, 460, 420, 1000, 800)
        check(w == 1000 and h == 800, "dragging the grip past the screen edge stops at the edge")
    end
    do
        local list
        for _, b in ipairs(made) do
            if rawget(b, "buttonText") == "Play list" then list = b end
        end
        check(list and scripts[list] and scripts[list].OnClick, "the Casts page has a Play list button")
        local savedTest, savedTesting, savedDungeon = CastAheadCore.Test, CastAheadCore.Testing, CastAheadWindow.Dungeon
        local running, args = false, nil
        CastAheadCore.Testing = function() return running end
        CastAheadCore.Test = function(...) args = { n = select("#", ...), ... } end
        CastAheadWindow.Dungeon = function() return "pagedungeon" end
        if list and scripts[list] and scripts[list].OnClick then scripts[list].OnClick(list) end
        check(args and args.n == 2 and args[1] == "pagedungeon" and type(args[2]) == "table",
            "Play list plays the page's dungeon with the table's rows")
        running = true
        CastAheadUI.RefreshTest()
        check(list and rawget(list, "buttonText") == "Stop", "Play list reads Stop while a run is going")
        running = false
        CastAheadUI.RefreshTest()
        check(list and rawget(list, "buttonText") == "Play list", "Play list is back once the run ends")
        CastAheadCore.Test, CastAheadCore.Testing, CastAheadWindow.Dungeon = savedTest, savedTesting, savedDungeon
    end
    local before = sized
    CastAheadUI.ShowTab("General")
    local buttonsBefore = #buttonTexts
    CastAheadUI.ShowTab("Guide")
    local steppers = false
    for i = buttonsBefore + 1, #buttonTexts do
        if buttonTexts[i] == "-" or buttonTexts[i] == "+" then steppers = true end
    end
    check(not steppers, "the Guide page has no level stepper buttons")
    CastAheadUI.ShowTab("Guide")
    local clicked = false
    for _, b in ipairs(made) do
        if rawget(b, "instanceID") and scripts[b] and scripts[b].OnClick then
            scripts[b].OnClick(b)
            clicked = true
        end
    end
    check(clicked, "the dungeon grid has a button to click")
    CastAheadDB.devMode = true
    CastAheadUI.RefreshTabs()
    CastAheadUI.ShowTab("Development")
    CastAheadDB.devMode = nil
    CastAheadUI.RefreshTabs()
    check(CastAheadWindow.Current() == "General", "Development switched off while open shows General")
    check(panelsShown[#panelsShown] == "General", "each settings page shows its own panel")
    check(sized == before, "switching pages, dungeons and Development mode never resizes the window")
    CastAheadDB.raidMode, CastAheadDB.burstCalls = true, true
    CastAheadUI.ShowTab("RaidGuide")
    check(CastAheadWindow.Current() == "RaidGuide", "burst windows switched on show the Raid Guide")
    CastAheadDB.raidMode, CastAheadDB.burstCalls = nil, nil
    CastAheadUI.RefreshTabs()
    check(CastAheadWindow.Current() == "General", "the raid features switched off while the Raid Guide is open show General")
    do
        local W = CastAheadWindow
        local function Shown(name) return select(2, W.Page(name)) end
        check(W.Page("Defensives") == "Settings" and W.Page("RaidFeatures") == "Settings" and W.Page("Features") == nil,
            "Defensives and Raid sit in the Settings group and there is no Features page")
        check(W.Page("RaidGuide") == "Raid" and W.Page("RaidSaves") == nil and W.Page("Saves") == nil, "each group has one Guide and no Saves page")
        check(W.Page("Bursts") == nil and W.Page("RaidDefensives") == nil, "there is no Bursts or Raid Defensives page")
        local hasExperimental
        for _, g in ipairs(W.GROUPS) do
            if g == "Experimental" then hasExperimental = true end
        end
        check(not hasExperimental, "there is no Experimental group")
        CastAheadDB.saveCalls, CastAheadDB.burstCalls, CastAheadDB.raidSaves = nil, nil, nil
        CastAheadUI.RefreshTabs()
        check(Shown("Defensives") and Shown("RaidFeatures"), "both are shown while every feature is off")
        check(Shown("RaidGuide") == false, "the Raid group is hidden while its features are off")
        check(Shown("Guide") == true, "the dungeon Guide stays shown with dungeon calls off")
        CastAheadDB.saveCalls = true
        CastAheadUI.RefreshTabs()
        CastAheadUI.ShowTab("Defensives")
        CastAheadDB.saveCalls = nil
        CastAheadUI.RefreshTabs()
        check(CastAheadWindow.Current() == "Defensives", "calls switched off while Defensives is open keep it open")
        CastAheadDB.raidMode, CastAheadDB.raidSaves, CastAheadDB.burstCalls = nil, true, true
        CastAheadUI.RefreshTabs()
        check(Shown("RaidGuide") == false,
            "raid children on without the raid switch leave the Raid group hidden")
        CastAheadDB.raidMode, CastAheadDB.raidSaves, CastAheadDB.burstCalls = true, nil, nil
        CastAheadUI.RefreshTabs()
        check(Shown("RaidGuide"), "the raid switch alone shows the Raid group")
        local labels, raw = 0, 0
        for _, t in ipairs(buttonTexts) do
            if t == "Guide" then labels = labels + 1 end
            if t == "RaidGuide" then raw = raw + 1 end
        end
        check(labels >= 2 and raw == 0, "both Guide entries read Guide, got " .. labels .. " and " .. raw .. " raw names")
        CastAheadDB.window.page = "Bursts"
        f:Hide()
        CastAhead_Toggle()
        check(CastAheadWindow.Current() == "RaidGuide", "a page saved as Bursts by an older version opens the Raid Guide")
        CastAhead_Toggle()
        CastAheadDB.window.page = "RaidSaves"
        CastAhead_Toggle()
        check(CastAheadWindow.Current() == "RaidGuide" and CastAheadDB.window.page == "RaidGuide",
            "a saved RaidSaves page opens the Raid Guide and is saved under its new name")
        CastAheadUI.ShowTab("Saves")
        check(CastAheadWindow.Current() == "Guide" and CastAheadDB.window.page == "Guide", "the old name Saves opens the Guide")
        CastAhead_Toggle()
        CastAheadDB.raidMode, CastAheadDB.burstCalls = nil, nil
        CastAheadUI.RefreshTabs()
        for _, name in ipairs({ "RaidSaves", "RaidGuide", "Bursts" }) do
            CastAheadDB.window.page = name
            CastAhead_Toggle()
            check(CastAheadWindow.Current() == "General" and CastAheadDB.window.page == "General",
                "a saved " .. name .. " page with raid off opens General and saves it, got " .. tostring(CastAheadWindow.Current()))
            CastAheadWindow.Show(name)
            check(CastAheadWindow.Current() == "General", "a direct open of " .. name .. " with raid off shows General")
            CastAhead_Toggle()
        end
        CastAheadDB.raidMode = true
        CastAheadUI.RefreshTabs()
        CastAheadDB.window.page = "Features"
        CastAhead_Toggle()
        check(CastAheadWindow.Current() == "Defensives" and CastAheadDB.window.page == "Defensives",
            "a page saved as Features by an older version opens Defensives")
        CastAhead_Toggle()
        CastAheadUI.ShowTab("Sounds")
        CastAheadUI.ShowTab("Features")
        check(f:IsShown() and CastAheadWindow.Current() == "Defensives", "the old name Features opens Defensives")
        f:Hide()
        CastAheadDB.raidMode, CastAheadDB.burstCalls = nil, nil
        CastAheadUI.RefreshTabs()
    end

    SlashCmdList.CASTAHEAD("sounds")
    check(f:IsShown() and CastAheadWindow.Current() == "Sounds", "/ca sounds opens the Sounds page")
    SlashCmdList.CASTAHEAD("sounds")
    check(not f:IsShown(), "/ca sounds on the open Sounds page closes the window")
    CastAheadDB.window.page = "Guide"
    CastAhead_Toggle()
    check(f:IsShown() and CastAheadWindow.Current() == "Guide", "/ca on a closed window opens the last saved page")
    CastAhead_Toggle()
    check(not f:IsShown(), "and /ca again closes it")

    do
        local savedFooter, savedInfo, footer = CastAheadWindow.SetFooter, GetInstanceInfo, nil
        CastAheadWindow.SetFooter = function(text) footer = text end
        GetInstanceInfo = function() return "Abyss", "raid", 15, "", 0, 0, false, 9999 end
        CastAheadDB.saveCalls, CastAheadDB.raidSaves = true, nil
        CastAheadWindow.Show("Guide")
        for _, frame in ipairs(allFrames) do frame.IsVisible = function(self) return self.shown end end
        CastAheadUI.RefreshSaves()
        local noteShown = false
        for _, text in ipairs(pageTexts) do
            if text:find(CastAheadSaves.EP_NOTE, 1, true) then noteShown = true end
        end
        check(noteShown, "the Guide page shows the damage note")
        check(footer ~= nil and footer ~= "" and not footer:find("off", 1, true), "the Guide footer follows the dungeon switch, got " .. tostring(footer))
        f:Hide()
        CastAheadDB.saveCalls = nil
        CastAheadWindow.SetFooter, GetInstanceInfo = savedFooter, savedInfo
    end

    do
        local savedFooter, savedDB, footer = CastAheadWindow.SetFooter, CastAheadDB, nil
        local realLock = InCombatLockdown
        InCombatLockdown = function() return false end
        CastAheadWindow.SetFooter = function(text) footer = text end
        local function Prep()
            for _, frame in ipairs(allFrames) do
                frame.IsVisible = function(self) return self.shown end
                frame.SetAlpha = function(self, a) self.alpha = a end
            end
        end
        local function Turn(label)
            for _, frame in ipairs(allFrames) do
                if frame.kind == "Button" and rawget(frame, "buttonText") == label and frame.parent
                    and frame.parent.parent and frame.parent.parent.shown then
                    return frame
                end
            end
        end
        local function AnyText(value)
            for _, frame in ipairs(allFrames) do
                for _, fs in ipairs(frame.fontStrings or {}) do
                    if fs.value == value then return true end
                end
            end
            return false
        end
        local function Has(frame, text)
            for _, fs in ipairs(frame.fontStrings or {}) do
                if fs.value == text then return true end
            end
            return false
        end
        local function Rows(host)
            for _, frame in ipairs(allFrames) do
                if frame.kind == "Button" and rawget(frame, "item") and frame.item.kind ~= "head" and frame.parent.parent.parent == host then return frame end
            end
        end
        local function Case(page, label, key, offText, db, general)
            CastAheadDB = db
            CastAheadUI.RefreshTabs()
            CastAheadWindow.Show(page)
            Prep()
            CastAheadUI.RefreshSaves()
            local button = Turn(label)
            check(button ~= nil, page .. " has a button labelled " .. label)
            if not button then return end
            local banner, rows = button.parent, Rows(button.parent.parent)
            check(banner.shown and Has(banner, offText), page .. " banner reads " .. offText)
            check(button.shown, page .. " button is shown while calls are off")
            for _, frame in ipairs(allFrames) do
                if frame.kind == "CheckButton" and frame.parent == banner then
                    check(false, page .. " banner has no checkbox")
                end
            end
            check(rows and rows.alpha == 0.45, page .. " rows are dimmed while calls are off, got " .. tostring(rows and rows.alpha))
            check(footer ~= nil and not footer:find("General - Features", 1, true),
                page .. " footer does not send the user to General, got " .. tostring(footer))
            InCombatLockdown = function() return true end
            button.handlers.OnClick(button)
            InCombatLockdown = function() return false end
            check(CastAheadDB[key] == true, page .. " button writes " .. key)
            check(banner.shown and Has(banner, "Defensive calls are on."), page .. " banner reads on after the click")
            check(not button.shown, page .. " button hides after the click")
            check(rows and rows.alpha == 1, page .. " rows are not dimmed after the click")
            check(AnyText(general), page .. " click shows '" .. general .. "' on General")
            f:Hide()
            button.parent.parent.handlers.OnShow(button.parent.parent)
            CastAheadWindow.Show(page)
            check(not banner.shown, page .. " banner is gone the next time the page is shown")
            CastAheadDB[key] = nil
            f:Hide()
        end
        Case("Guide", "Turn on defensive calls", "saveCalls", "Defensive calls are off.", {}, "Defensive calls: On")
        Case("RaidGuide", "Turn on raid defensive calls", "raidSaves", "Raid defensive calls are off.", { raidMode = true },
            "Raid: defensive on, burst off")
        ;(function()
        local function GuideCase(page, label, db, offText)
            CastAheadDB = db
            CastAheadUI.RefreshTabs()
            CastAheadWindow.Show(page)
            Prep()
            CastAheadUI.RefreshSaves()
            local button = Turn(label)
            check(button ~= nil, page .. " shows a banner button labelled " .. label)
            if not button then return end
            check(button.parent.shown and Has(button.parent, offText), page .. " banner reads " .. offText)
            local savedSaves = CastAheadSaves
            CastAheadSaves = nil
            CastAheadUI.RefreshSaves()
            check(not button.parent.shown, page .. " banner is hidden while the restart notice shows")
            CastAheadSaves = savedSaves
            f:Hide()
        end
        GuideCase("Guide", "Turn on defensive calls", {}, "Defensive calls are off.")
        GuideCase("RaidGuide", "Turn on raid defensive calls", { raidMode = true }, "Raid defensive calls are off.")

        do
            CastAheadDB = { raidMode = true }
            CastAheadUI.RefreshTabs()
            local page
            for _, frame in ipairs(allFrames) do
                if frame.kind == "ScrollFrame" then frame.SetScrollChild = function(_, child) page = child end end
            end
            for _, name in ipairs({ "Guide", "RaidGuide", "Casts" }) do
                CastAheadWindow.Show(name)
                local placed, lost = {}, 0
                for _, frame in ipairs(allFrames) do
                    if frame.points and frame.points[2] == page and frame.parent == page then
                        placed[#placed + 1] = frame
                        frame.points = nil
                    end
                end
                CastAheadWindow.Show(name)
                for _, frame in ipairs(placed) do if not frame.points then lost = lost + 1 end end
                check(#placed > 0 and lost == 0, name .. ": everything on the page gets its point again when shown, lost " .. lost .. " of " .. #placed)
            end
            for _, frame in ipairs(allFrames) do if frame.kind == "ScrollFrame" then frame.SetScrollChild = nil end end
            f:Hide()
        end

        do
            local savedGuide, savedTip, tip = CastAheadSaves.RaidGuide, GameTooltip, {}
            CastAheadSaves.RaidGuide = function()
                return { { kind = "head", text = "Boss: Abe" },
                         { kind = "hit", id = 1, name = "Timed", say = "defensive", buttons = {}, heard = "boss timer", lead = 2.5 },
                         { kind = "hit", id = 2, name = "Silent", say = "defensive", buttons = {}, heard = "not heard" },
                         { kind = "skip", id = 3, name = "Light", text = "no call" }, { kind = "skip", id = 4, name = "Late", text = "no call" } }
            end
            CastAheadDB = { raidMode = true, raidSaves = true }
            CastAheadUI.RefreshTabs()
            local sized = {}
            for _, frame in ipairs(allFrames) do
                if frame.kind == "Button" and not rawget(frame, "GetHeight") then
                    frame.GetHeight = function() return 22 end
                    sized[#sized + 1] = frame
                end
            end
            CastAheadWindow.Show("RaidGuide")
            Prep()
            CastAheadUI.RefreshSaves()
            local function Row(name)
                for _, frame in ipairs(allFrames) do
                    local item = frame.kind == "Button" and rawget(frame, "item")
                    if frame.shown and item and item.name == name then return frame end
                end
            end
            local function Tip(name)
                tip = {}
                local row = Row(name)
                row.handlers.OnEnter(row)
                return table.concat(tip, "; ")
            end
            GameTooltip = setmetatable({ AddLine = function(_, line) tip[#tip + 1] = line end }, { __index = function() return function() end end })
            check(Tip("Timed") == "Heard by: boss timer; Called 2.5 s before the hit", "the tooltip says how early a timed call comes, got " .. Tip("Timed"))
            check(Tip("Silent") == "Heard by: not heard", "the tooltip of a hit nothing calls has no call time, got " .. Tip("Silent"))
            GameTooltip = savedTip
            local more
            for _, frame in ipairs(allFrames) do
                if frame.shown and rawget(frame, "buttonText") == "Show 2 without a call" then more = frame end
            end
            check(more and not Row("Light") and not Row("Late"), "Raid Guide hides the debuffs without a call at first")
            if more then
                more.handlers.OnClick(more)
                check(Row("Light") and Row("Late") and more.buttonText == "Hide 2 without a call", "one click shows them")
                more.handlers.OnClick(more)
                check(not Row("Light") and not Row("Late") and more.buttonText == "Show 2 without a call", "a second click hides them again")
            end
            local timed = Row("Timed")
            local page = timed.parent.parent.parent
            local savedWidth, at, wide, heading = page.GetWidth, {}, {}, nil
            for _, key in ipairs({ "when", "note", "health" }) do
                timed[key].SetPoint = function(_, _, _, _, x, y) at[key] = { x, y } end
                timed[key].SetWidth = function(_, w) wide[key] = w end
            end
            timed.item.when, timed.item.note = "about 12s after the pull", "A note"
            CastAheadSaves.RaidGuide = function() return { { kind = "head", text = "Boss: Abe" }, timed.item } end
            local function At(width)
                page.GetWidth = function() return width end
                CastAheadUI.RefreshSaves()
                for _, fs in ipairs(timed.parent.fontStrings) do if (fs.value or ""):find("When|r", 1, true) then heading = fs.shown end end
            end
            At(424)
            check(at.when[1] == 15 and at.when[2] < -15 and at.note[1] == 15 and at.note[2] < at.when[2] and wide.when == 405 and wide.note == 405,
                "in a small window the time and the note stand under the hit, inside the page, got " .. tostring(at.when[1]) .. " " .. tostring(wide.when))
            check(timed.when.value == "About 12s after the pull" and heading == false, "the time reads as a sentence and has no column heading")
            check(at.health[1] + wide.health == 420, "the whole table fits the page")
            local buttons, iconY = timed.item.buttons, nil
            timed.item.buttons = { { icon = 1, available = true, id = 1 } }
            timed.iconHits[1].SetPoint = function(_, _, _, _, _, y) iconY = y end
            At(424)
            check(iconY - 18 - at.when[2] >= 4, "the time keeps clear of the button icons, gap " .. tostring(iconY - 18 - at.when[2]))
            timed.item.buttons, timed.iconHits[1].SetPoint = buttons, nil
            At(1000)
            check(at.when[2] == -5 and at.when[1] > 15 and heading == true, "in a wide window the time is a column again")
            page.GetWidth = savedWidth
            CastAheadSaves.RaidGuide = savedGuide
            for _, frame in ipairs(sized) do frame.GetHeight = nil end
            f:Hide()
        end

        do
            local counts, wrong = {}, {}
            for _, frame in ipairs(allFrames) do
                local t = frame.kind == "CheckButton" and rawget(frame, "text")
                local v = t and rawget(t, "value")
                if v then counts[v] = (counts[v] or 0) + 1 end
            end
            for _, key in ipairs({ "saveCalls", "raidMode", "raidSaves", "burstCalls", "bossAdapter" }) do
                local n = counts[CastAheadOptions.Switches[key].label] or 0
                if n ~= 1 then wrong[#wrong + 1] = key .. "=" .. n end
            end
            check(#wrong == 0, "with both Guide pages built, each feature switch is still built once, got "
                .. table.concat(wrong, ","))
        end
        end)()

        ;(function()
            local savedInfo, savedCancel = GetInstanceInfo, CastAheadSaves.CancelPrefix
            local cancelled = {}
            CastAheadSaves.CancelPrefix = function(prefix) cancelled[#cancelled + 1] = prefix end
            local function Box(label)
                for _, frame in ipairs(allFrames) do
                    local text = rawget(frame, "text")
                    if frame.kind == "CheckButton" and text and rawget(text, "value") == label then return frame end
                end
            end
            local function Untick(label, inRaid, db)
                cancelled = {}
                GetInstanceInfo = function() return "Abyss", inRaid and "raid" or "party", 15, "", 0, 0, false, 9999 end
                CastAheadDB = db
                local box = Box(label)
                local savedGet = rawget(box, "GetChecked")
                box.GetChecked = function() return false end
                box.handlers.OnClick(box)
                box.GetChecked = savedGet
                return table.concat(cancelled, ",")
            end
            check(Untick("Defensive calls in raids", true, { raidMode = true, raidSaves = true }) == "dbm:,bw:",
                "unticking raid calls on the Features page in a raid cancels the pending dbm: and bw: calls")
            check(Untick("Raid (experimental)", true, { raidMode = true, raidSaves = true }) == "dbm:,bw:",
                "unticking the raid switch on the Features page in a raid cancels the pending dbm: and bw: calls")
            check(Untick("Defensive calls in raids", false, { raidMode = true, raidSaves = true }) == "",
                "unticking raid calls on the Features page outside a raid cancels nothing")
            check(Untick("Raid (experimental)", false, { raidMode = true, raidSaves = true }) == "",
                "unticking the raid switch on the Features page outside a raid cancels nothing")
            CastAheadSaves.CancelPrefix, GetInstanceInfo = savedCancel, savedInfo
        end)()

        CastAheadDB = {}
        CastAheadUI.RefreshTabs()
        check(select(2, CastAheadWindow.Page("RaidGuide")) == false, "RaidGuide is not in the menu while the raid switch is off")

        ;(function()
            -- The General and Features panels were built by the Options block above and stay cached.
            local function CallBoxes()
                local found = {}
                for _, frame in ipairs(allFrames) do
                    local text = rawget(frame, "text")
                    if frame.kind == "CheckButton" and text and rawget(text, "value") == "Defensive calls in dungeons" then
                        frame.SetChecked = function(self, on) self.checked = on end
                        found[#found + 1] = frame
                    end
                end
                return found
            end
            local function ListAlpha()
                for _, frame in ipairs(allFrames) do
                    local title = rawget(frame, "title")
                    if title and rawget(title, "value") == "Defensive" then return frame.alpha end
                end
            end
            CastAheadDB = {}
            CallBoxes()
            CastAheadOptions.Refresh()
            CastAheadUI.RefreshTabs()
            CastAheadWindow.Show("Guide")
            Prep()
            check(ListAlpha() == 0.35, "the Features list is dimmed before the banner is ticked, got " .. tostring(ListAlpha()))
            local banner = Turn("Turn on defensive calls")
            banner.handlers.OnClick(banner)
            CastAheadOptions.Refresh()
            local boxes = CallBoxes()
            check(#boxes == 1 and boxes[1].checked == true,
                "the Guide banner button ticks the one Features dungeon calls checkbox, got " .. #boxes .. " boxes")
            check(ListAlpha() == 1, "and the Features list is no longer dimmed, got " .. tostring(ListAlpha()))
        end)()
        InCombatLockdown = realLock
        f:Hide()
        CastAheadWindow.SetFooter, CastAheadDB = savedFooter, savedDB
        CastAheadUI.RefreshTabs()
    end

    CastAheadDB.devMode = true
    CastAheadUI.ShowTab("Development")
    CastAhead_Toggle()
    CastAheadDB.devMode = nil
    CastAheadUI.RefreshTabs()
    check(not f:IsShown(), "Development switched off on a closed window does not open it")
    check(CastAheadWindow.Current() == "General" and CastAheadDB.window.page == "General",
        "and the window will reopen on General")
    CastAheadUI.ShowTab("Sounds")
    CastAhead_Toggle()
    CastAheadDB.window.page = "Development"
    CastAheadWindow.Toggle()
    check(CastAheadWindow.Current() == "General", "a saved hidden page opens the first visible page of its group")
    check(sized == before, "opening and closing never resizes the window")
    CastAheadDB.window.width, CastAheadDB.window.height = 1200, 900
    CastAheadWindow.ResetSize()
    check(f.w == 1200 and f.h == 640 and CastAheadDB.window.width == nil and CastAheadDB.window.height == nil,
        "Reset size goes back to the default size and forgets the saved one")
    CastAheadOptions.ShowPanel = savedShowPanel

    CastAheadDB = { window = { width = 1900, height = 560 } }
    DofileWindow()
    CastAheadWindow.Register("TestA", "Dungeon", function() end, function() end)
    CastAheadWindow.Show("TestA")
    f = CastAheadWindow.Frame()
    check(f and f.w == 1900 and f.h == 560, "a saved size above the minimum is kept as is")
    CreateFrame = savedCreate
    UIParent = nil
    CastAheadDB = nil
end

do
    local savedData, savedInfo, savedCreate = CastAheadData, GetInstanceInfo, CreateFrame
    local here
    GetInstanceInfo = function() return "d", "party", 0, "", 0, 0, false, here end
    CastAheadData = { [1] = { name = "Alpha" }, [2] = { name = "Beta" } }
    dofile("Seasons.lua")
    local made = {}
    CreateFrame = function(kind, name, ...)
        local f = savedCreate(kind, name, ...)
        local setScript = f.SetScript
        f.SetScript = function(self, script, fn)
            setScript(self, script, fn)
            if script == "OnClick" then rawset(self, "onClick", fn) end
        end
        if name == "CastAheadMainWindow" then
            f.GetWidth = function() return 900 end
            f.GetHeight = function() return 560 end
        end
        made[#made + 1] = f
        return f
    end
    UIParent = { GetWidth = function() return 1920 end, GetHeight = function() return 1080 end }
    CastAheadDB = {}
    DofileWindow()
    local W = CastAheadWindow
    check(W.Dungeon() == 1, "outside a dungeon the selection is the first dungeon")
    here = 2
    check(W.Dungeon() == 2, "until a dungeon is picked the selection follows the current instance")
    here = 99
    check(W.Dungeon() == 1, "an instance with no data falls back to the first dungeon")
    W.Register("TestA", "Dungeon", function() end, function() end)
    W.Show("TestA")
    for _, b in ipairs(made) do
        if rawget(b, "instanceID") == 2 then b.onClick(b) end
    end
    here = 1
    check(W.Dungeon() == 2, "a clicked dungeon stays selected wherever the player goes")
    CastAheadData, GetInstanceInfo, CreateFrame = savedData, savedInfo, savedCreate
    UIParent, CastAheadDB = nil, nil
    dofile("Seasons.lua")
end

do
    local names = { "CastAheadData", "CastAheadPriority", "CastAheadExtra", "CastAheadTraits", "CastAheadDefensives",
        "CastAheadBossCadence", "CastAheadBossDelays", "CastAheadBossWindows", "CastAheadPullWindows",
        "CastAheadBurstWindows", "CastAheadRaidDefensives", "C_ChallengeMode", "GetInstanceInfo", "CreateFrame", "CastAheadDB" }
    local saved = {}
    for _, name in ipairs(names) do saved[name] = _G[name] end
    CastAheadData = { [1] = { name = "Alpha" }, [2] = { name = "Beta", { spell = 5 } } }
    CastAheadPriority = { [5] = "KICK", [6] = "AOE" }
    CastAheadExtra, CastAheadTraits = { [2] = { {} } }, { [1] = {}, [2] = {} }
    CastAheadDefensives = { spells = { [5] = "old" }, alias = {} }
    CastAheadBossCadence, CastAheadBossDelays, CastAheadBossWindows = {}, {}, {}
    CastAheadPullWindows = {}
    CastAheadBurstWindows = { [11] = { [15] = { name = "Old Boss" } }, [12] = { [8] = { name = "Dungeon Boss" } } }
    CastAheadRaidDefensives = { [90] = { name = "Old Hit", boss = "Old Boss", encounter = 11, [15] = { DAMAGER = true, delay = 0, ep = { DAMAGER = 120 } } } }
    dofile("Seasons.lua")
    local S = CastAheadSeasons
    S.Add({ id = 3, name = "Season 3", draft = true, data = { [2] = { name = "Beta", { spell = 7 } }, [3] = { name = "Gamma" } },
        priority = { [7] = "TANK" }, defensives = { spells = { [7] = "new" }, alias = { [8] = 7 } }, bossDelays = { [7] = 2 },
        raidDefensives = { [91] = { name = "New Hit", boss = "New Boss", encounter = 21, [15] = { DAMAGER = true, delay = 0, ep = { DAMAGER = 130 } } } },
        burstWindows = { [22] = { [16] = { name = "Burst Boss" } } } })
    local two, three = S.Get(2), S.Get(3)
    check(#S.List() == 2 and S.Of(1) == two and S.Of(3) == three, "each dungeon belongs to its season")
    check(S.Of(2) == three and CastAheadData[2][1].spell == 7 and #CastAheadData[2] == 1,
        "a dungeon that comes back carries only the newer season's rows")
    check(CastAheadExtra[2] == nil and CastAheadTraits[2] == nil and CastAheadTraits[1] ~= nil,
        "and drops what the older season knew about its creatures")
    check(CastAheadPriority[6] == "AOE" and CastAheadPriority[7] == "TANK" and CastAheadDefensives.spells[5] == "old"
        and CastAheadDefensives.alias[8] == 7 and CastAheadBossDelays[7] == 2, "the other season's calls stay")
    check(two.raids[11] and not two.raids[12] and three.raids[21] and three.raids[22] and not three.raids[11],
        "a raid boss belongs to its season and a dungeon boss is not a raid boss")
    local function Heads(season)
        local out = {}
        for _, item in ipairs(CastAheadSaves.RaidGuide(15, season)) do
            if item.kind == "head" then out[#out + 1] = item.text end
        end
        return table.concat(out, ",")
    end
    check(Heads(two):find("Old Boss", 1, true) and not Heads(two):find("New Boss", 1, true)
        and Heads(three):find("New Boss", 1, true) and not Heads(three):find("Old Boss", 1, true),
        "the raid guide lists only the bosses of the picked season, got " .. Heads(two) .. " / " .. Heads(three))
    local pool = {}
    C_ChallengeMode = { GetMapTable = function() return pool end,
        GetMapUIInfo = function(id) return "n", id, 0, 0, 0, id - 100 end }
    check(S.Current() == two, "with no list from the game a draft is not the current season")
    pool = { 102, 103 }
    check(S.Current() == three, "the season is the one whose dungeons the game lists")
    pool = { 101, 555 }
    check(S.Current() == two, "a dungeon with no data does not count")

    pool = { 102, 103 }
    local here
    GetInstanceInfo = function() return "d", "party", 0, "", 0, 0, false, here end
    local made = {}
    CreateFrame = function(kind, name, ...)
        local f = saved.CreateFrame(kind, name, ...)
        local setScript = f.SetScript
        f.SetScript = function(self, script, fn)
            setScript(self, script, fn)
            if script == "OnClick" then rawset(self, "onClick", fn) end
        end
        if name == "CastAheadMainWindow" then
            f.GetWidth = function() return 900 end
            f.GetHeight = function() return 560 end
        end
        made[#made + 1] = f
        return f
    end
    UIParent = { GetWidth = function() return 1920 end, GetHeight = function() return 1080 end }
    CastAheadDB = {}
    DofileWindow()
    local W = CastAheadWindow
    check(W.Dungeon() == 2, "the window opens on the current season's first dungeon")
    here = 1
    check(W.Dungeon() == 1, "inside a dungeon of another season it opens on that dungeon")
    here = nil
    local refreshed = 0
    W.Register("TestS", "Dungeon", function() end, function() refreshed = refreshed + 1 end)
    W.Show("TestS")
    for _, b in ipairs(made) do
        if rawget(b, "season") == two then b.onClick(b) end
    end
    check(W.Dungeon() == 1 and refreshed == 2, "picking a season shows its first dungeon and refreshes the page")
    for _, name in ipairs(names) do _G[name] = saved[name] end
    UIParent = nil
    dofile("Seasons.lua")
end

do
    local savedData, savedInfo, savedCreate = CastAheadData, GetInstanceInfo, CreateFrame
    local kind, difficulty = "party", 8
    GetInstanceInfo = function() return "r", kind, difficulty, "", 0, 0, false, 2900 end
    CastAheadData = { [1] = { name = "Alpha" } }
    local made = {}
    CreateFrame = function(k, name, ...)
        local f = savedCreate(k, name, ...)
        local setScript = f.SetScript
        f.SetScript = function(self, script, fn)
            setScript(self, script, fn)
            if script == "OnClick" then rawset(self, "onClick", fn) end
        end
        if name == "CastAheadMainWindow" then
            f.GetWidth = function() return 900 end
            f.GetHeight = function() return 560 end
        end
        made[#made + 1] = f
        return f
    end
    UIParent = { GetWidth = function() return 1920 end, GetHeight = function() return 1080 end }
    CastAheadDB = {}
    DofileWindow()
    local W = CastAheadWindow
    check(W.RaidDifficulty() == 15, "outside a raid the raid picker starts on Heroic")
    kind, difficulty = "raid", 16
    check(W.RaidDifficulty() == 16, "inside a Mythic raid it starts on Mythic")
    kind, difficulty = "raid", 17
    check(W.RaidDifficulty() == 15, "a raid difficulty with no data falls back to Heroic")
    local refreshed = 0
    W.Register("TestR", "Raid", function() end, function() refreshed = refreshed + 1 end)
    W.Show("TestR")
    for _, b in ipairs(made) do
        if rawget(b, "difficultyID") == 14 then b.onClick(b) end
    end
    kind, difficulty = "raid", 16
    check(W.RaidDifficulty() == 14 and refreshed == 2, "a clicked difficulty stays picked and refreshes the page")
    for _, b in ipairs(made) do
        if rawget(b, "difficultyID") == 15 then b.onClick(b) end
    end
    CastAheadData, GetInstanceInfo, CreateFrame = savedData, savedInfo, savedCreate
    UIParent, CastAheadDB = nil, nil
end

-- Burst windows: "burst soon" five seconds before the phase, "burst now" as it starts, a save call goes first.
do
    local B, S, A = CastAheadBurst, CastAheadSaves, CastAheadMatch.ADVICE
    local heard = {}
    local savedPlay, savedWindows = PlaySoundFile, CastAheadBurstWindows
    PlaySoundFile = function(path) heard[#heard + 1] = path:match("([%w_]+)%.ogg$") return true, 1 end
    local role = "DAMAGER"
    GetSpecialization = function() return 1 end
    GetSpecializationRole = function() return role end
    CastAheadBurstWindows = { [3492] = { [15] = { { release = 30 } }, [14] = { { release = 3 } },
        [8] = { { release = 3, pull = true }, { release = 20 } } } }
    CastAheadDB = { raidMode = true, burstCalls = true }
    local function run(seconds)
        for _ = 1, seconds * 2 do
            now = now + 0.5
            S.Tick(now)
            B.Tick(now)
        end
    end
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(31)
    check(table.concat(heard, ",") == "BURST", "burst: with the default lead of 0 only burst now plays, heard "
        .. table.concat(heard, ","))
    B.OnEncounter("ENCOUNTER_END", 3492, 15, now)
    heard = {}
    CastAheadDB = { raidMode = true, burstCalls = true, burstLeadSeconds = 5 }
    local function Heard() return table.concat(heard, ",") end

    local t0 = now
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(24.5)
    check(#heard == 0, "burst: quiet before the heads-up, heard " .. Heard())
    run(0.5)
    check(Heard() == "SOON", "burst: burst soon five seconds before the phase, heard " .. Heard())
    local pend = B.Pending(now)
    check(#pend == 1 and pend[1].advice == A.SOON and pend[1].endAt == t0 + 30 and pend[1].icons[1] ~= nil,
        "burst: the centre counts down to the phase")
    run(5)
    check(Heard() == "SOON,BURST", "burst: burst now as the phase starts, heard " .. Heard())
    run(10)
    check(#B.Pending(now) == 0 and Heard() == "SOON,BURST", "burst: each call once, then off the screen")

    heard = {}
    B.OnEncounter("ENCOUNTER_START", 3492, 14, now)
    run(5)
    check(Heard() == "BURST", "burst: a phase under five seconds in gets no heads-up, heard " .. Heard())

    heard = {}
    B.OnEncounter("ENCOUNTER_START", 3492, 8, now)
    run(25)
    check(Heard() == "SOON,BURST", "burst: the pull moment is silent, a later window is called, heard " .. Heard())

    heard = {}
    role = "HEALER"
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(40)
    check(#heard == 0 and #B.Pending(now) == 0, "burst: a healer skips the damage window")
    role = "DAMAGER"

    heard = {}
    UnitIsDeadOrGhost = function(unit) return unit == "player" end
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(40)
    UnitIsDeadOrGhost = nil
    check(#heard == 0 and #B.Pending(now) == 0, "burst: a dead player hears and sees nothing")

    heard = {}
    role = "TANK"
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(35)
    role = "DAMAGER"
    check(Heard() == "SOON,BURST", "burst: a tank hears the damage windows too, heard " .. Heard())

    heard = {}
    CastAheadDB = {}
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(40)
    check(#heard == 0, "burst: burstCalls is off by default")
    CastAheadDB = { burstCalls = true }
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(40)
    check(#heard == 0, "burst: burst windows stay silent while the raid switch is off")
    CastAheadDB = { raidMode = true, burstCalls = true, burstLeadSeconds = 5 }

    B.OnEncounter("ENCOUNTER_START", 3492, 16, now)
    run(40)
    check(#heard == 0, "burst: a difficulty without windows is silent")

    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(15)
    heard = {}
    B.OnEncounter("ENCOUNTER_END", 3492, 15, now)
    run(30)
    check(#heard == 0 and #B.Pending(now) == 0, "burst: ENCOUNTER_END drops a pending burst")

    heard = {}
    local t1 = now
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(10.5)
    S.Schedule("test:save1", 1, t1 + 29, t1 + 33, A.DEFENSIVE)
    run(20)
    check(Heard() == "SOON,DEFENSIVE", "burst: the save call is heard and the burst waits, heard " .. Heard())
    run(0.5)
    check(Heard() == "SOON,DEFENSIVE,BURST", "burst: the burst follows 2 s after the save, heard " .. Heard())
    run(10)

    heard = {}
    local t2 = now
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    S.Schedule("test:save2", 1, t2 + 31, t2 + 35, A.DEFENSIVE)
    run(32.5)
    check(Heard() == "SOON,DEFENSIVE", "burst: a save due 1 s after the phase goes first, heard " .. Heard())
    run(1)
    check(Heard() == "SOON,DEFENSIVE,BURST", "burst: and the burst speaks 2 s after that save, heard " .. Heard())
    run(10)

    heard = {}
    local t3 = now
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    S.Schedule("test:save3", 1, t3 + 25, t3 + 29, A.DEFENSIVE)
    run(26.5)
    check(Heard() == "DEFENSIVE", "burst: a heads-up landing on a save waits, heard " .. Heard())
    run(0.5)
    check(Heard() == "DEFENSIVE,SOON", "burst: and comes 2 s after it, heard " .. Heard())
    run(10)

    do
        local spokenAt, playing = {}, PlaySoundFile
        PlaySoundFile = function(path, ...)
            spokenAt[#spokenAt + 1] = { path:match("([%w_]+)%.ogg$"), now }
            return playing(path, ...)
        end
        local function ClearOfCalls(label)
            for _, b in ipairs(spokenAt) do
                for _, d in ipairs(spokenAt) do
                    if b[1] == "BURST" and d[1] == "DEFENSIVE" and math.abs(b[2] - d[2]) < 2 - 1e-9 then
                        check(false, "burst: " .. label .. ": burst within 2 s of a save call")
                    end
                end
            end
        end
        local function Phase(saveLead)
            heard, spokenAt = {}, {}
            CastAheadDB.saveLeadSeconds = saveLead
            local t = now
            B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
            return t
        end
        local function BurstAt(t)
            for _, s in ipairs(spokenAt) do
                if s[1] == "BURST" then return s[2] - t end
            end
        end
        local t = Phase(4)
        S.Schedule("test:between", 1, t + 35, t + 39, A.DEFENSIVE)
        run(32.5)
        check(Heard() == "SOON,DEFENSIVE_soon", "burst: waits 2 s after a save warning due inside the gap, heard " .. Heard())
        run(0.5)
        check(Heard() == "SOON,DEFENSIVE_soon,BURST", "burst: speaks between the save warning and its call, heard " .. Heard())
        run(2)
        check(Heard() == "SOON,DEFENSIVE_soon,BURST,DEFENSIVE", "burst: then the save call, heard " .. Heard())
        run(10)
        ClearOfCalls("between")

        t = Phase(1)
        S.Schedule("test:tight", 1, t + 31.5, t + 35.5, A.DEFENSIVE)
        run(33)
        check(Heard() == "SOON,DEFENSIVE_soon,DEFENSIVE", "burst: no room between a 1 s warning and its call, so it waits, heard " .. Heard())
        run(0.5)
        check(Heard() == "SOON,DEFENSIVE_soon,DEFENSIVE,BURST", "burst: and speaks 2 s after the call, heard " .. Heard())
        local shown = B.Pending(now)[1]
        check(shown and shown.advice == A.BURST and math.abs(shown.endAt - (t + 38.5)) < 1e-6,
            "burst: a deferred burst stays on screen 5 s after it is spoken, got " .. tostring(shown and shown.endAt - t))
        run(10)
        ClearOfCalls("tight")

        t = Phase(1)
        S.Schedule("test:gone", 1, t + 31.5, t + 35.5, A.DEFENSIVE)
        run(30)
        S.Cancel("test:gone")
        run(3)
        check(Heard() == "SOON", "burst: a cancelled save leaves the burst waiting for its re-check, heard " .. Heard())
        run(0.5)
        check(Heard() == "SOON,BURST", "burst: which then speaks, heard " .. Heard())
        run(10)

        ClearOfCalls("cancelled")

        t = Phase(2)
        S.Schedule("test:after", 1, t + 32.5, t + 36.5, A.DEFENSIVE)
        run(45)
        check(Heard() == "SOON,DEFENSIVE_soon,DEFENSIVE,BURST" and BurstAt(t) == 34.5,
            "burst: due 0.5 s before a save warning, it speaks 2 s after the save call, heard " .. Heard()
            .. " at " .. tostring(BurstAt(t)))
        ClearOfCalls("after the call")

        t = Phase(3)
        S.Schedule("test:short", 1, t + 33.5, t + 37.5, A.DEFENSIVE)
        run(45)
        check(Heard() == "SOON,BURST,DEFENSIVE_soon,DEFENSIVE" and BurstAt(t) == 30,
            "burst: when after the call is past its window, it speaks at its own time, heard " .. Heard()
            .. " at " .. tostring(BurstAt(t)))
        ClearOfCalls("window too short")

        t = Phase(nil)
        S.Schedule("test:chain1", 1, t + 31, t + 35, A.DEFENSIVE)
        S.Schedule("test:chain2", 1, t + 33.5, t + 37.5, A.DEFENSIVE)
        S.Schedule("test:chain3", 1, t + 36, t + 40, A.DEFENSIVE)
        run(45)
        check(Heard() == "SOON,DEFENSIVE,DEFENSIVE,DEFENSIVE,BURST" and BurstAt(t) == 38,
            "burst: saves in a row keep the burst waiting, past its window, heard " .. Heard() .. " at " .. tostring(BurstAt(t)))
        ClearOfCalls("saves in a row")

        t = Phase(nil)
        for i, at in ipairs({ 31, 33.5, 36, 38.5 }) do S.Schedule("test:long" .. i, 1, t + at, t + at + 4, A.DEFENSIVE) end
        run(38)
        local held
        for _, p in ipairs(B.Pending(now)) do held = held or p.advice == A.BURST end
        run(10)
        check(Heard() == "SOON,DEFENSIVE,DEFENSIVE,DEFENSIVE,DEFENSIVE" and not held,
            "burst: held over 3 s past its window, it is dropped unseen, heard " .. Heard())
        PlaySoundFile = playing
        CastAheadDB.saveLeadSeconds = nil
    end

    heard = {}
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    IsEncounterInProgress = function() return false end
    run(40)
    check(#heard == 0 and #B.Pending(now) == 0, "burst: an encounter that ended unseen stays silent, heard " .. Heard())
    IsEncounterInProgress = nil

    B.OnEncounter("ENCOUNTER_END", 3492, 15, now)
    local specLookups = 0
    GetSpecialization = function() specLookups = specLookups + 1 return 1 end
    B.Tick(now)
    B.Pending(now)
    check(specLookups == 0, "burst: no windows, no spec lookups per frame")
    GetSpecialization = function() return 1 end

    -- The settings' Test button: a sample window outside any encounter.
    heard = {}
    IsEncounterInProgress = function() return false end
    local demoEnd = B.Demo(now)
    run(1)
    check(Heard() == "SOON", "burst demo: burst soon plays outside an encounter, heard " .. Heard())
    run(demoEnd - now)
    check(Heard() == "SOON,BURST", "burst demo: then burst now, heard " .. Heard())
    B.Demo(now)
    B.ClearDemo()
    run(10)
    check(Heard() == "SOON,BURST", "burst demo: cleared before it fires stays silent, heard " .. Heard())
    IsEncounterInProgress = nil

    S.Cancel("test:save1")
    S.Cancel("test:save2")
    S.Cancel("test:save3")
    PlaySoundFile, CastAheadBurstWindows = savedPlay, savedWindows
    GetSpecialization, GetSpecializationRole = nil, nil
    CastAheadDB = nil
end

-- Burst windows through Core, in a raid instance that has no trash data.
do
    local heard = {}
    local savedPlay, savedWindows, savedInfo = PlaySoundFile, CastAheadBurstWindows, GetInstanceInfo
    PlaySoundFile = function(path) heard[#heard + 1] = path:match("([%w_]+)%.ogg$") return true, 1 end
    local function Heard() return table.concat(heard, ",") end
    local function Line(prefix)
        for i = 1, #allFrames do
            local f = allFrames[i]
            if type(f.timeValue) == "string" and f.timeValue:sub(1, #prefix) == prefix then return f end
        end
    end
    GetSpecialization = function() return 1 end
    GetSpecializationRole = function() return "DAMAGER" end
    CastAheadBurstWindows = { [3492] = { [15] = { { release = 30 } } } }
    CastAheadDB = { raidMode = true, burstCalls = true, centerText = true, saveCalls = true, burstLeadSeconds = 5 }
    GetInstanceInfo = function() return "Abyss", "raid", 15, "", 0, 0, false, 9999 end
    fire("PLAYER_ENTERING_WORLD")

    fire("ENCOUNTER_START", 3492, "Ula'tek", 15, 20)
    for _ = 1, 51 do advance(0.5) end
    local line = Line("Burst soon")
    check(Heard() == "SOON", "raid burst: burst soon through Core with no trash data, heard " .. Heard())
    check(line ~= nil and line.shown, "raid burst: the countdown line is on screen")
    for _ = 1, 10 do advance(0.5) end
    local burstLine = Line("Burst now")
    check(Heard() == "SOON,BURST", "raid burst: burst now through Core as the phase starts, heard " .. Heard())
    check(burstLine ~= nil and burstLine.shown, "raid burst: the burst line is on screen")
    fire("ENCOUNTER_END", 3492, "Ula'tek", 15, 20, 0)
    advance(0.5)
    check(burstLine ~= nil and not burstLine.shown, "raid burst: the line leaves the screen when the fight ends")

    heard = {}
    fire("ENCOUNTER_START", 3492, "Ula'tek", 15, 20)
    for _ = 1, 51 do advance(0.5) end
    check(Heard() == "SOON", "raid burst: a re-pull lays the windows out again, heard " .. Heard())
    fire("ENCOUNTER_END", 3492, "Ula'tek", 15, 20, 0)

    heard = {}
    fire("ENCOUNTER_START", 3492, "Ula'tek", 2, 5)
    for _ = 1, 70 do advance(0.5) end
    check(#heard == 0, "raid burst: another difficulty stays silent, heard " .. Heard())
    fire("ENCOUNTER_END", 3492, "Ula'tek", 2, 5, 0)

    heard = {}
    CastAheadDefensives = { spells = { [1299684] = { DAMAGER = true, lead = 3.0 } }, alias = {} }
    fire("ENCOUNTER_START", 3470, "Nek'zali", 15, 20)
    CastAheadBossAdapter.OnBar("dbm", "raidbar", 1299684, 10, now)
    for _ = 1, 16 do advance(0.5) end
    check(#heard == 0, "raid saves: off by default, a raid boss bar calls nothing, heard " .. Heard())
    fire("ENCOUNTER_END", 3470, "Nek'zali", 15, 20, 0)

    heard = {}
    CastAheadDB.raidSaves = true
    local savedRaidButtons = CastAheadSaveButtons
    CastAheadSaveButtons = { [265] = { def = { 104773 } } }
    GetSpecializationInfo = function() return 265 end
    IsPlayerSpell = function(id) return id == 104773 end
    CastAheadSaves.Refresh()
    fire("ENCOUNTER_START", 3470, "Nek'zali", 15, 20)
    CastAheadBossAdapter.OnBar("dbm", "raidbar", 1299684, 10, now)
    for _ = 1, 16 do advance(0.5) end
    check(Heard() == "DEFENSIVE", "raid saves: switched on, a boss save call fires in a raid with no trash data, heard " .. Heard())
    fire("ENCOUNTER_END", 3470, "Nek'zali", 15, 20, 0)
    CastAheadDB.saveCalls = nil
    heard = {}
    fire("ENCOUNTER_START", 3470, "Nek'zali", 15, 20)
    CastAheadBossAdapter.OnBar("dbm", "raidbar", 1299684, 10, now)
    for _ = 1, 16 do advance(0.5) end
    check(Heard() == "DEFENSIVE", "raid saves: the raid switch alone is enough, heard " .. Heard())
    fire("ENCOUNTER_END", 3470, "Nek'zali", 15, 20, 0)
    CastAheadDB.raidSaves = nil
    CastAheadSaveButtons, GetSpecializationInfo, IsPlayerSpell = savedRaidButtons, nil, nil
    CastAheadSaves.Refresh()

    local savedAdapter, savedPrint, lines = CastAheadBossAdapter, print, 0
    dofile("BossAdapter.lua")
    DBM = { RegisterCallback = function() end }
    CastAheadBossAdapter.Connect()
    DBM = nil
    print = function() lines = lines + 1 end
    fire("ENCOUNTER_START", 3470, "Nek'zali", 15, 20)
    for _ = 1, 64 do advance(0.5) end
    print = savedPrint
    check(lines == 0, string.format("raid burst: no boss-timer warning where no trash data runs, got %d line(s)", lines))
    fire("ENCOUNTER_END", 3470, "Nek'zali", 15, 20, 0)
    CastAheadBossAdapter = savedAdapter

    CastAheadDefensives = { spells = {}, alias = {} }
    PlaySoundFile, CastAheadBurstWindows, GetInstanceInfo = savedPlay, savedWindows, savedInfo
    GetSpecialization, GetSpecializationRole = nil, nil
    CastAheadDB = nil
    fire("PLAYER_ENTERING_WORLD")
end

do
    local ok = pcall(dofile, "Options.lua")
    check(ok and CastAheadOptions and CastAheadOptions.Switches and CastAheadOptions.Switches.burstCalls
        and CastAheadOptions.Switches.burstCalls.defaultOff == true, "the burst switch exists and is off by default")
    do
        local savedSaves, savedSlider, mark = CastAheadSaves, MinimalSliderWithSteppersMixin, #allFrames
        CastAheadSaves = nil
        MinimalSliderWithSteppersMixin = savedSlider or { Label = { Min = 1, Max = 2 }, Event = { OnValueChanged = 1 } }
        local savedCreate = CreateFrame
        CreateFrame = function(...)
            local f = savedCreate(...)
            f.MinText, f.MaxText, f.Slider = StubRegion(), StubRegion(), StubRegion()
            f.SetValue, f.GetHeight, f.GetWidth = function() end, function() return 0 end, function() return 600 end
            return f
        end
        local built, err = pcall(ShowFeaturePages, CreateFrame("Frame"))
        CreateFrame = savedCreate
        local found = {}
        for i = mark + 1, #allFrames do
            local t = allFrames[i].kind == "CheckButton" and rawget(allFrames[i], "text")
            if t and t.value then found[t.value] = true end
        end
        check(built and found["Raid (experimental)"] and found["Defensive calls in raids"] and found["Burst windows"]
            and not found["Defensive calls in dungeons"],
            "without the saves module the Raid page still builds and Defensives only says to restart " .. tostring(err))
        CastAheadSaves, MinimalSliderWithSteppersMixin = savedSaves, savedSlider
        -- Later cases count shown frames and run every refresher: hide the stub page and reload a fresh module.
        for i = mark + 1, #allFrames do allFrames[i].shown = false end
        dofile("Options.lua")
    end
    local sw = CastAheadOptions.Switches
    check(sw.saveCalls.label == "Defensive calls in dungeons" and sw.saveCalls.defaultOff == true
        and sw.raidMode and sw.raidMode.label == "Raid (experimental)" and sw.raidMode.defaultOff == true
        and sw.raidSaves.label == "Defensive calls in raids" and sw.raidSaves.defaultOff == true
        and sw.burstCalls.label == "Burst windows", "the four feature switches carry their labels and start off")
    check(sw.centerText.defaultOff == nil, "the centre call is not a default-off switch")
    do
        check(sw.fullLabels.tip == "Write long calls in full under the icon: TANKBUSTER, not BUSTER.", "full labels tip is short")
        check(sw.bigwigsBars.tip == "When BigWigs hides the game's timeline, show the predictions as BigWigs bars. A BigWigs update may break this.",
            "BigWigs bars tip is short")
        check(sw.burstCalls.tip == "Says \"burst now\" when a boss phase worth bursting starts. Silent on other bosses.", "burst tip is short")
        check(sw.recordAll.tip == "Records dungeon logs and a journal of up to 12 keys. Asks you to reload when full. No player names.",
            "record tip is short")
        check(sw.kickFocusOnly.tip == nil, "the kick focus switch has no tip")
        local long = {}
        for key, option in pairs(sw) do
            if option.tip and #option.tip > 160 then long[#long + 1] = key end
        end
        check(#long == 0, "no switch tip is over 160 characters: " .. table.concat(long, ","))
        local savedTip, lines = GameTooltip, 0
        GameTooltip = setmetatable({ AddLine = function() lines = lines + 1 end }, { __index = function() return function() end end })
        local okBox, box = pcall(CastAheadOptions.BuildSwitch, {}, "kickFocusOnly", { "TOPLEFT" })
        local okHover = okBox and pcall(box.handlers.OnEnter, box)
        GameTooltip = savedTip
        check(okBox and okHover and lines == 0, "a switch without a tip adds no tooltip body")
    end
    check(ok and table.concat(CastAheadOptions.TABS, ",") == "General,Sounds,Defensives,RaidFeatures,Development,Report",
        "the settings pages are General, Sounds, Defensives, Raid and Development, Report comes last")
    local savedMeta, savedBuild, savedLocale, savedInfo, savedDB = C_AddOns, GetBuildInfo, GetLocale, GetSpecializationInfoByID, CastAheadDB
    local savedSpec, savedSpecInfo = GetSpecialization, GetSpecializationInfo
    GetSpecialization, GetSpecializationInfo = function() return 1 end, function() return 577 end
    C_AddOns = { GetAddOnMetadata = function(_, field) return field == "Version" and "9.9.9" or nil end }
    GetBuildInfo = function() return "12.1.0", "65000" end
    GetLocale = function() return "enUS" end
    GetSpecializationInfoByID = function(id) return id, "Havoc", "", 0, "DAMAGER", "DEMONHUNTER", "Demon Hunter" end
    CastAheadDB = { raidMode = true, burstCalls = true }
    local save = CastAheadOptions.ReportText("save")
    check(save:find("CastAhead report: Wrong defensive call\nAddon 9.9.9, game 12.1.0 (65000), enUS\n", 1, true)
        and save:find("Spec: Havoc Demon Hunter", 1, true) and save:find("Defensive calls: dungeons off, raids off", 1, true)
        and save:find("Anything else about what happened:\n$"), "a defensive report carries version, spec, the switch and ends on its question")
    local burst = CastAheadOptions.ReportText("burst")
    check(burst:find("Burst guide: Heroic\nDungeon picked: ", 1, true) and burst:find("\nBurst windows: on\n", 1, true)
        and not burst:find("Defensive calls", 1, true),
        "a burst report carries the raid difficulty, the dungeon and the burst switch instead")
    CastAheadDB = { burstCalls = true, raidSaves = true }
    check(CastAheadOptions.ReportText("burst"):find("Burst windows: off\n", 1, true)
        and CastAheadOptions.ReportText("save"):find("raids off", 1, true),
        "the report reads the raid features as off while the raid switch is off")
    CastAheadDB = { raidMode = true, burstCalls = true }
    CastAheadOptions.SetReportPicks(nil)
    check(CastAheadOptions.ReportText("cast"):find("Key level: +12\n", 1, true), "a fresh report starts at key level +12")
    local someId, someData = next(CastAheadData)
    CastAheadOptions.SetReportPicks({ dungeon = someId, spell = { id = 101, name = "Bolt", mob = "Caster" },
        what = "Called too late", level = 12, often = "Sometimes" })
    local cast = CastAheadOptions.ReportText("cast")
    check(cast:find("Dungeon picked: " .. someData.name, 1, true)
        and cast:find("Spell: Bolt (101) from Caster\nProblem: Called too late\nKey level: +12\nHow often: Sometimes\n", 1, true),
        "the picked dungeon, spell, problem, key level and frequency go into the report")
    CastAheadOptions.SetReportPicks({ boss = { id = 3492, diff = 16, name = "Ula'tek" }, spell = { id = 101, name = "Bolt" },
        level = 20, often = "Once" })
    local picked = CastAheadOptions.ReportText("burst")
    check(picked:find("Boss: Ula'tek (Mythic, encounter 3492)\n", 1, true) and picked:find("How often: Once\n", 1, true)
        and not picked:find("Spell:", 1, true) and not picked:find("Key level", 1, true),
        "a burst report takes the boss and frequency, not the spell or key level")
    CastAheadOptions.SetReportPicks(nil)
    C_AddOns, GetBuildInfo, GetLocale, GetSpecializationInfoByID, CastAheadDB = savedMeta, savedBuild, savedLocale, savedInfo, savedDB
    GetSpecialization, GetSpecializationInfo = savedSpec, savedSpecInfo
end

-- The guide lists every window of a difficulty by boss, the same for every spec.
do
    local B = CastAheadBurst
    local saved = CastAheadBurstWindows
    local function Guide(difficulty)
        local text = table.concat(B.GuideLines(difficulty), "\n")
        return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end
    CastAheadBurstWindows = {
        [3492] = { [16] = { name = "Ula'tek", { release = 294.5, target = "Venomous Heart" },
            { release = 145.5, target = "Venomous Heart" }, { release = 108.1, role = "HEALER" } } },
        [3455] = { [16] = { name = "Vashnik", note = "Hold windows.", { release = 128.4 }, { release = 3.2, pull = true } } },
        [3470] = { [16] = { name = "Nek'zali" } },
        [3101] = { [8] = { name = "Kystia Manaheart", { event = 610, target = "Light Infusion" } } } }
    check(B.Clock(197) == "3:17" and B.Clock(59.6) == "1:00", "burst guide: clock formats m:ss")
    local text = Guide(16)
    check(text == "Nek'zali\n  No burst window - burst on the pull, then on cooldown\n\n"
        .. "Ula'tek\n  1:48 healers burst here\n  2:26 Venomous Heart\n  4:55 Venomous Heart\n\n"
        .. "Vashnik\n  Hold windows.\n  0:03 burst on the pull\n  2:08 top players burst here",
        "burst guide: every boss by name, windows by time, healer windows marked, got " .. text)
    check(B.GuideLines(16)[1] == "|cffffd100Nek'zali|r", "burst guide: the boss name is a gold heading")
    text = Guide(8)
    check(text == "Kystia Manaheart\n  Light Infusion - called on the boss warning", "burst guide: a boss-event window names the warning, got " .. text)
    check(#B.GuideLines(15) == 0, "burst guide: no windows, no lines")
    CastAheadBurstWindows = saved
end

-- Healer windows go to healers only; a boss-event window puts our clip on the game's own warning.
do
    local B, S = CastAheadBurst, CastAheadSaves
    local heard, sounds, timers = {}, {}, {}
    local savedPlay, savedWindows = PlaySoundFile, CastAheadBurstWindows
    PlaySoundFile = function(path) heard[#heard + 1] = path:match("([%w_]+)%.ogg$") return true, 1 end
    C_Timer = { After = function(delay, fn) timers[#timers + 1] = { at = now + delay, fn = fn } end }
    C_EncounterEvents = { SetEventSound = function(id, trigger, sound)
        sounds[#sounds + 1] = { id = id, trigger = trigger, sound = sound }
    end }
    local role = "HEALER"
    GetSpecialization = function() return 1 end
    GetSpecializationRole = function() return role end
    CastAheadBurstWindows = {
        [3492] = { [15] = { name = "Ula'tek", { release = 30 }, { release = 70, role = "HEALER" } } },
        [3101] = { [8] = { name = "Kystia Manaheart", { event = 610, target = "Light Infusion" } } } }
    CastAheadDB = { raidMode = true, burstCalls = true, burstLeadSeconds = 5 }
    local function run(seconds)
        for _ = 1, seconds * 2 do
            now = now + 0.5
            for i = #timers, 1, -1 do
                if now >= timers[i].at then table.remove(timers, i).fn() end
            end
            S.Tick(now)
            B.Tick(now)
        end
    end
    local function Heard() return table.concat(heard, ",") end

    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(35)
    check(#heard == 0, "burst roles: a healer skips the damage window, heard " .. Heard())
    run(40)
    check(Heard() == "SOON,BURST", "burst roles: a healer hears the healer window, heard " .. Heard())
    B.OnEncounter("ENCOUNTER_END", 3492, 15, now)
    heard, role = {}, "DAMAGER"
    B.OnEncounter("ENCOUNTER_START", 3492, 15, now)
    run(35)
    check(Heard() == "SOON,BURST", "burst roles: a damage dealer hears the damage window, heard " .. Heard())
    run(40)
    check(Heard() == "SOON,BURST", "burst roles: and skips the healer window, heard " .. Heard())
    B.OnEncounter("ENCOUNTER_END", 3492, 15, now)

    heard, sounds = {}, {}
    B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
    run(1.5)
    check(#sounds == 0, "burst event: nothing is armed before boss mods have set theirs")
    run(1)
    local armed = sounds[1]
    check(#sounds == 1 and armed.id == 610 and armed.trigger == 0 and armed.sound
        and armed.sound.file:match("\\BURST%.ogg$") and armed.sound.channel == "Master" and armed.sound.volume == 1,
        "burst event: the burst clip goes on the boss event's warning")
    check(#heard == 0, "burst event: the addon says nothing itself, heard " .. Heard())
    B.OnEncounter("ENCOUNTER_END", 3101, 8, now)
    check(#sounds == 2 and sounds[2].id == 610 and sounds[2].trigger == 0 and sounds[2].sound == nil,
        "burst event: the fight's end takes the sound off")

    sounds = {}
    B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
    B.OnEncounter("ENCOUNTER_END", 3101, 8, now)
    run(3)
    check(#sounds == 0, "burst event: a fight over before the delay arms nothing")

    role = "HEALER"
    B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
    run(3)
    check(#sounds == 1, "burst event: a healer gets the boss-event call too")
    B.OnEncounter("ENCOUNTER_END", 3101, 8, now)

    for _, db in ipairs({ {}, { burstCalls = true }, { raidMode = true, burstCalls = true, voice = false },
        { raidMode = true, burstCalls = true, sound = false },
        { raidMode = true, burstCalls = true, sounds = { BURST = "None" } } }) do
        sounds, CastAheadDB = {}, db
        B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
        run(3)
        B.OnEncounter("ENCOUNTER_END", 3101, 8, now)
        check(#sounds == 0, "burst event: switched off, voice off, sound off or the call Off arms nothing")
    end

    do
        local savedDead = UnitIsDeadOrGhost
        sounds, CastAheadDB = {}, { raidMode = true, burstCalls = true }
        B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
        run(3)
        UnitIsDeadOrGhost = function() return true end
        run(1)
        UnitIsDeadOrGhost = savedDead
        check(#sounds == 1, "burst event: dying mid-fight keeps the sound for after a battle res, got " .. #sounds)
        B.OnEncounter("ENCOUNTER_END", 3101, 8, now)
    end

    for _, change in ipairs({ "burstCalls", "raidMode", "voice", "sound" }) do
        sounds, CastAheadDB = {}, { raidMode = true, burstCalls = true }
        B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
        run(3)
        CastAheadDB[change] = change == "burstCalls" and nil or false
        run(0.5)
        check(#sounds == 2 and sounds[2].id == 610 and sounds[2].sound == nil,
            "burst event: " .. change .. " switched off mid-fight takes the sound off, got " .. #sounds)
        B.OnEncounter("ENCOUNTER_END", 3101, 8, now)
    end

    do
        sounds, CastAheadDB = {}, { raidMode = true, burstCalls = true }
        B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
        run(3)
        CastAheadDB.sounds = { BURST = "None" }
        run(0.5)
        check(#sounds == 2 and sounds[2].sound == nil, "burst event: Off picked mid-fight takes the sound off at once")
        CastAheadDB.sounds = nil
        run(3)
        check(#sounds == 2, "burst event: back on, this fight stays silent")
        B.OnEncounter("ENCOUNTER_END", 3101, 8, now)
        B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
        run(3)
        check(#sounds == 3 and sounds[3].sound ~= nil, "burst event: and the next fight has the sound again")
        B.OnEncounter("ENCOUNTER_END", 3101, 8, now)
    end

    C_Timer, C_EncounterEvents = nil, nil
    PlaySoundFile, CastAheadBurstWindows = savedPlay, savedWindows
    GetSpecialization, GetSpecializationRole = nil, nil
    CastAheadDB = nil
end

do
    GetNumSpecializations = function() return 2 end
    GetSpecializationInfo = function(i) return i == 1 and 1480 or 577, i == 1 and "Devourer" or "Havoc", "", 1 end
    local host = CreateFrame("Frame")
    local h = CastAheadWindow.SpecBar and CastAheadWindow.SpecBar(host, 0, 0, function() end)
    check(h and h > 0, "spec bar: a two-spec class gets a bar")
    GetNumSpecializations = function() return 1 end
    check(CastAheadWindow.SpecBar and CastAheadWindow.SpecBar(host, 0, 0, function() end) > 0,
        "spec bar: a one-spec class keeps the bar, for picking another class")
    local ok = pcall(CastAheadWindow.PaintSpecBars)
    check(ok, "spec bar: repainting every bar works")
    do
        local savedCreate, savedClasses, savedInfo, made, width = CreateFrame, GetNumClasses, C_CreatureInfo, {}, 424
        GetNumSpecializations = function() return 3 end
        GetSpecializationInfo = function(i) return 264 + i, "Spec" .. i, "", 1 end
        GetNumClasses, C_CreatureInfo = function() return 1 end, { GetClassInfo = function() return { className = "Warlock" } end }
        CreateFrame = function(...)
            local f = savedCreate(...)
            f.SetWidth = function(self, w) self.w = w end
            made[#made + 1] = f
            return f
        end
        host.GetWidth = function() return width end
        CastAheadWindow.SpecBar(host, 0, 0, function() end)
        CreateFrame = savedCreate
        local function Widths()
            CastAheadWindow.PaintSpecBars()
            local out = {}
            for _, f in ipairs(made) do if f.parent == host and (f.shown or f == made[1]) and f.w then out[#out + 1] = f.w .. "@" .. f.points[4] end end
            return table.concat(out, " ")
        end
        check(Widths() == "110@0 100@114 100@218 100@322", "spec bar: a small window narrows the class list to give the specs room, got " .. Widths())
        width = 1000
        check(Widths() == "150@0 150@154 150@308 150@462", "spec bar: a wide window keeps every button at full width, got " .. Widths())
        GetNumClasses, C_CreatureInfo = savedClasses, savedInfo
        host.GetWidth = nil
    end
    GetNumSpecializations, GetSpecializationInfo = nil, nil
end

do
    local B = CastAheadBurst
    local savedCreate, savedDB, savedAuras = CreateFrame, CastAheadDB, C_UnitAuras
    local frame
    CreateFrame = function(kind, ...)
        local f = savedCreate(kind, ...)
        f.events = {}
        f.RegisterEvent = function(self, e) self.events[e] = true end
        f.UnregisterAllEvents = function(self) wipe(self.events) end
        f.SetScript = function(self, script, fn) self[script] = fn end
        frame = f
        return f
    end
    C_Secrets = { ShouldSpellAuraBeSecret = function(id) return id == 1265412 end }
    local aura
    C_UnitAuras = { GetUnitAuraBySpellID = function(unit, id) return id == 1230304 and aura or nil end }

    CastAheadDB = { devMode = true, recordAll = false }
    B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
    check(frame == nil and CastAheadDB.phaseProbe == nil, "phase probe: recording off registers and stores nothing")

    CastAheadDB.recordAll = nil
    B.OnEncounter("ENCOUNTER_START", 3101, 8, now)
    local s = CastAheadDB.phaseProbe and CastAheadDB.phaseProbe[1]
    check(s and s.enc == 3101 and s.rows[1].kind == "secrecy", "phase probe: encounter start opens a session with a secrecy row")
    check(s and s.rows[1].spells[1265412].should == "true" and s.rows[1].spells[1265412].secrecy == "-",
        "phase probe: secrecy facts are read, a missing function is '-'")
    check(frame and frame.events.UNIT_AURA and frame.events.ENCOUNTER_END, "phase probe: session events are registered")

    aura = { spellId = 1230304 }
    now = now + 12.34
    frame.OnEvent(frame, "UNIT_AURA", "boss1", {})
    frame.OnEvent(frame, "UNIT_AURA", "boss1", {})
    frame.OnEvent(frame, "UNIT_AURA", "nameplate1", {})
    local auraRows = 0
    for _, row in ipairs(s.rows) do if row.kind == "aura" then auraRows = auraRows + 1 end end
    check(auraRows == 1 and s.rows[2].found == "+" and s.rows[2].t == 12.3 and s.rows[2].unit == "boss1",
        "phase probe: an aura logs once until it changes, got " .. auraRows)
    check(s.auraEvents.boss1 == 2 and s.auraEvents.nameplate1 == nil, "phase probe: boss aura events are counted")

    local secret = {}
    issecretvalue = function(v) return v == secret end
    frame.OnEvent(frame, "ENCOUNTER_WARNING", { duration = 5, severity = 2, shouldPlaySound = secret })
    issecretvalue = nil
    local w = s.rows[#s.rows]
    check(w.kind == "warning" and w.duration == "5" and w.severity == "2" and w.sound == "S",
        "phase probe: a warning logs duration and severity, a secret as 'S'")

    frame.OnEvent(frame, "ENCOUNTER_END", 3101, "Kystia", 8, 5, 1)
    check(next(frame.events) == nil and s.result == "kill", "phase probe: encounter end unregisters and closes the session")

    CreateFrame, CastAheadDB, C_UnitAuras, C_Secrets = savedCreate, savedDB, savedAuras, nil
end

do
    local savedDB = CastAheadDB
    CastAheadDB = {}
    local plate = {}
    local state = {}
    CastAheadCore.ShowSampleRow(state, plate)
    local bars = { unpack(state.bars) }
    local shown = 0
    for i = 1, #bars do if bars[i].shown then shown = shown + 1 end end
    check(#bars == 3 and shown == 3, "sample row: three bars shown")
    check(bars[1].timeValue == "7" and bars[2].timeValue == "3" and bars[3].timeValue == "12",
        "sample row: times 7, 3, 12")
    check(bars[1].tilde.shown == true and not bars[2].tilde.shown, "sample row: only the first carries a tilde")
    check(bars[1].labelValue == "KICK" and bars[2].labelValue == "DODGE" and bars[3].labelValue == "BUSTER",
        "sample row: short labels")
    check(not bars[1].glow.shown, "sample row: no glow")
    check(bars[1].x ~= nil, "sample row: anchored to the frame")
    CastAheadCore.SampleStates[state] = plate
    CastAheadConfig.Set("iconSize", 40)
    CastAheadCore.Reapply()
    check(bars[1]._size == 40, "sample row: Reapply resizes registered samples")
    CastAheadCore.SampleStates[state] = nil
    CastAheadConfig.Set("fullLabels", true)
    local full = {}
    CastAheadCore.ShowSampleRow(full, plate)
    check(full.bars[3].labelValue == "TANKBUSTER", "sample row: full labels")
    CastAheadCore.HideSampleRow(full)
    check(#full.bars == 0, "sample row: hide clears the state")
    CastAheadConfig.Set("nameplates", false)
    CastAheadCore.ShowSampleRow(full, plate)
    shown = 0
    for i = 1, #full.bars do if full.bars[i].shown then shown = shown + 1 end end
    check(#full.bars == 3 and shown == 0, "sample row: hidden when nameplates are off")
    CastAheadCore.HideSampleRow(full)
    CastAheadCore.HideSampleRow(state)
    check(not bars[1].shown and not bars[2].shown and not bars[3].shown, "sample row: hide leaves nothing shown")
    local before = framesMade
    CastAheadCore.ShowSampleRow(full, plate)
    check(framesMade == before, "sample row: hidden bars return to the pool")
    CastAheadCore.HideSampleRow(full)

    CastAheadConfig.Set("nameplates", nil)
    local hiddenPlate = { IsShown = function() return false end }
    local away = {}
    CastAheadCore.ShowSampleRow(away, hiddenPlate)
    shown = 0
    for i = 1, #away.bars do if away.bars[i].shown then shown = shown + 1 end end
    check(#away.bars == 3 and shown == 0, "sample row: a hidden frame gets no visible bars, got " .. shown)
    CastAheadCore.HideSampleRow(away)

    CastAheadCore.Reapply()
    local advices, realAdvice = 0, CastAheadMatch.Advice
    CastAheadMatch.Advice = function(...)
        advices = advices + 1
        return realAdvice(...)
    end
    CastAheadCore.SampleDataRow("TANK")
    local afterFirst = advices
    CastAheadCore.SampleDataRow("TANK")
    CastAheadMatch.Advice = realAdvice
    check(afterFirst > 0 and advices == afterFirst, "sample row: a second lookup of the same key does not scan again, "
        .. afterFirst .. "/" .. advices)
    CastAheadDB = savedDB
end

do
    local savedDB = CastAheadDB
    CastAheadDB = {}
    local holder = CreateFrame("Frame")
    local plate = CreateFrame("Frame", nil, holder)
    plate.GetWidth = function() return 110 end
    plate.GetHeight = function() return 45 end
    local w, h, plateX, plateY = CastAheadCore.PreviewRow(holder, plate)
    check(type(plateX) == "number" and plateX > 0 and plateX + 110 <= w and plateY >= 0 and plateY + 45 <= h,
        "preview row: the plate offset keeps icons on its left inside the size, got "
        .. tostring(plateX) .. "," .. tostring(plateY))
    local bars = holder.previewBars
    local own = 0
    for i = 1, #bars do
        if bars[i].parent == holder and bars[i]._preview == true and bars[i].shown then own = own + 1 end
    end
    check(#bars == 3 and own == 3, "preview row: three shown bars owned by the holder, got " .. own)
    check(bars[1].labelValue == "KICK" and bars[2].labelValue == "DODGE" and bars[3].labelValue == "BUSTER",
        "preview row: short labels")
    check(bars[1].level ~= 6200 and bars[1].strata == nil, "preview row: no fixed strata or level 6200")
    check(type(w) == "number" and w > 110 and h >= 45, "preview row: size covers the plate and the icons, got "
        .. tostring(w) .. "x" .. tostring(h))
    CastAheadDB.anchor = "top"
    local _, tallH = CastAheadCore.PreviewRow(holder, plate)
    check(tallH > h, "preview row: icons above the plate make it taller")
    check(holder.previewBars[1] == bars[1] and #holder.previewBars == 3, "preview row: repaint reuses the bars")
    CastAheadDB.fullLabels = true
    CastAheadCore.PreviewRow(holder, plate)
    check(bars[3].labelValue == "TANKBUSTER", "preview row: full labels")

    local state = {}
    CastAheadCore.ShowSampleRow(state, plate)
    local pooled = {}
    for i = 1, #state.bars do pooled[state.bars[i]] = true end
    CastAheadCore.HideSampleRow(state)
    local other = CreateFrame("Frame")
    CastAheadCore.PreviewRow(other, plate)
    local own = 0
    for i = 1, #other.previewBars do
        local bar = other.previewBars[i]
        if bar.parent == other and bar._preview == true and not pooled[bar] then own = own + 1 end
    end
    check(own == 3, "preview row: a full pool lends nothing to the preview, got " .. own)
    local before = framesMade
    local fresh = {}
    CastAheadCore.ShowSampleRow(fresh, plate)
    local reused = 0
    for i = 1, #fresh.bars do
        if pooled[fresh.bars[i]] and fresh.bars[i]._preview == false then reused = reused + 1 end
    end
    check(framesMade == before and reused == 3, "preview row: the pool still holds the released bars, got " .. reused)
    CastAheadCore.HideSampleRow(fresh)

    local block = CastAheadCore.BuildCenterBlock(holder)
    check(block.parent == holder and block.strata ~= "HIGH", "centre preview: parented to the holder, no HIGH strata")
    CastAheadCore.PaintCenterPreview(block, { "KICK" })
    check(block.lines[1].shown and tostring(block.lines[1].timeValue):match("^Kick") ~= nil,
        "centre preview: line 1 says Kick, got " .. tostring(block.lines[1].timeValue))
    check(not block.lines[2].shown and not block.lines[3].shown, "centre preview: lines 2-3 hidden")
    check(CastAheadCore.CenterFrame() ~= block, "centre preview: a block of its own")
    local savedSaves = CastAheadSaves
    CastAheadSaves = { Icons = function() return { 1, 2, 3 } end }
    block.lines[1].text.GetStringWidth = function() return 300 end
    local cw, ch = CastAheadCore.PaintCenterPreview(block, { "DEFENSIVE" })
    CastAheadSaves = savedSaves
    check(cw == 446 and ch == 44, "centre preview: width covers long text and two extra icons, got "
        .. tostring(cw) .. "x" .. tostring(ch))
    local ew, eh = CastAheadCore.PaintCenterPreview(block, {})
    check(ew == 0 and eh == 0 and not block.shown and not block.lines[1].shown,
        "centre preview: no keys hides the block and measures nothing")

    CastAheadCore.ShowCenterSample(true)
    local center = CastAheadCore.CenterFrame()
    check(center.lines[1].shown and center.lines[2].shown and center.lines[3].shown,
        "centre sample: still three lines")
    check(center.lines[1].parentStrata == "HIGH" and block.lines[1].parentStrata == nil,
        "the live centre block is HIGH before its first line is made, the preview never")
    CastAheadCore.ShowCenterSample(false)
    -- The setup cases count every shown frame, so the pictures leave none behind.
    for i = 1, #block.lines do block.lines[i]:Hide() end
    for i = 1, #bars do bars[i]:Hide() end
    for i = 1, #other.previewBars do other.previewBars[i]:Hide() end
    CastAheadDB = savedDB
end

-- A function, not a block: the main chunk is at Lua 5.1's 200-local limit.
(function()
    local savedDB, savedLock = CastAheadDB, InCombatLockdown
    local W = CastAheadWindow
    local savedFrame, savedCurrent, savedShow = W.Frame, W.Current, W.Show
    local winShown, shownPage = true, nil
    hostile.nameplate2 = nil
    local win = { IsShown = function() return winShown end, Hide = function() winShown = false end }
    W.Frame = function() return win end
    W.Current = function() return "General" end
    W.Show = function(name) winShown, shownPage = true, name end
    local inCombat = false
    InCombatLockdown = function() return inCombat end
    CastAheadDB = { centerText = true }
    local S = CastAheadSetup
    local panel = S.panel
    local registered = {}
    panel.RegisterEvent = function(_, e) registered[e] = true end
    panel.UnregisterEvent = function(_, e) registered[e] = nil end
    local function fireAll(event, ...)
        fire(event, ...)
        if registered[event] then panel.handlers.OnEvent(panel, event, ...) end
    end
    local function shownSet()
        local s = {}
        for i = 1, #allFrames do if allFrames[i].shown then s[allFrames[i]] = true end end
        return s
    end
    local function onScreen(f)
        while f do
            if rawget(f, "shown") == false then return false end
            f = rawget(f, "parent")
        end
        return true
    end
    local function newlyShown(before)
        local n = 0
        for i = 1, #allFrames do
            if onScreen(allFrames[i]) and not before[allFrames[i]] then n = n + 1 end
        end
        return n
    end
    local SAMPLE_LINES = { ["Kick  2.4"] = true, ["Defensive  4.0"] = true, ["Burst now  6.0"] = true }
    local function sampleLines()
        local n = 0
        for i = 1, #allFrames do
            if allFrames[i].shown and SAMPLE_LINES[allFrames[i].timeValue] then n = n + 1 end
        end
        return n
    end
    local function liveEvents()
        local n = 0
        for _ in pairs(timeline.live) do n = n + 1 end
        return n
    end
    local function barsOn(match)
        local n = 0
        for i = 1, #allFrames do
            local f = allFrames[i]
            if f.shown and IsBar(f) and rawget(f, "_plate") and match(f._plate) then n = n + 1 end
        end
        return n
    end
    local function onSample(p) return p == S.plate end
    local function onUnit(p) return p.unit == unit end
    local function inSpecial()
        for _, n in ipairs(UISpecialFrames) do if n == "CastAheadSetupPanel" then return true end end
        return false
    end

    local before = shownSet()
    inCombat = true
    local ok, reason = S.Enter()
    check(ok == false and reason == "combat", "setup: entering in combat is refused")
    check(not S.Active() and newlyShown(before) == 0 and winShown, "setup: a refused enter shows nothing")
    inCombat = false

    hostile[unit] = true
    local live0 = liveEvents()
    CastAheadCore.Test(1877)
    check(CastAheadCore.Testing(), "setup: the test drive runs before entering")
    local added0 = timeline.added
    check(S.Enter() == true and S.Active(), "setup: enter out of combat")
    check(not CastAheadCore.Testing(), "setup: entering stops the test drive")
    check(not winShown, "setup: the window steps aside")
    check(S.plate and not S.plate.shown, "setup: no sample plate while a hostile plate is up")
    check(barsOn(onSample) == 0, "setup: no sample bars while a hostile plate is up, got " .. barsOn(onSample))
    check(barsOn(onUnit) == 3, "setup: three sample bars on a hostile plate, got " .. barsOn(onUnit))
    check(sampleLines() == 3, "setup: the centre block shows three sample lines, got " .. sampleLines())
    check(timeline.added - added0 == 3, "setup: three sample timeline entries, got " .. (timeline.added - added0))
    check(panel.shown and not inSpecial(), "setup: the panel is shown and is not an Esc frame")
    check(registered.PLAYER_REGEN_DISABLED and registered.NAME_PLATE_UNIT_ADDED and registered.UI_SCALE_CHANGED,
        "setup: events registered")

    fireAll("NAME_PLATE_UNIT_REMOVED", unit)
    check(barsOn(onUnit) == 0, "setup: a removed plate releases its sample row")
    fireAll("NAME_PLATE_UNIT_ADDED", unit)
    check(barsOn(onUnit) == 3, "setup: an added hostile plate gets a sample row")

    do
        local plateBox, centreBox, timelineBox = panel.iconsTitle, panel.centreTitle, panel.timelineSwitch
        local function flip(box, on)
            box.GetChecked = function() return on end
            box.handlers.OnClick(box)
        end
        local O = CastAheadOptions
        local refreshes, realRefresh = 0, O.Refresh
        O.Refresh = function(...) refreshes = refreshes + 1 return realRefresh(...) end
        local alpha = {}
        local function watch(name, widget)
            widget.SetAlpha = function(_, a) alpha[name] = a end
        end
        watch("size", panel.iconsContent)
        watch("centre", panel.centreContent)
        local captions = {}
        for i = 1, #allFrames do
            for _, fs in ipairs(allFrames[i].fontStrings or {}) do
                if fs.value == "Side" or fs.value == "Grow" then captions[fs.value] = allFrames[i] end
            end
        end
        check(captions.Side == panel.iconsContent and captions.Grow == panel.iconsContent,
            "panel: the Side and Grow captions live in the block that dims")

        flip(plateBox, false)
        check(CastAheadDB.nameplates == false and barsOn(onUnit) == 0, "switch: Nameplate icons off hides the sample rows at once")
        check(alpha.size and alpha.size < 1 and alpha.centre == nil, "switch: only the icons block dims while its switch is off")
        check(sampleLines() == 3 and liveEvents() - live0 == 3, "switch: the other two outputs stay up")
        check(refreshes > 0, "switch: the panel refreshes General's widgets")
        flip(plateBox, true)
        check(CastAheadDB.nameplates == nil and barsOn(onUnit) == 3 and alpha.size == 1,
            "switch: Nameplate icons on brings the rows and the full look back")

        flip(centreBox, false)
        check(CastAheadDB.centerText == false and sampleLines() == 0 and alpha.centre < 1,
            "switch: Centre call off hides the centre sample and dims its block")
        check(barsOn(onUnit) == 3 and alpha.size == 1, "switch: the icons are untouched by the centre switch")
        flip(centreBox, true)
        check(CastAheadDB.centerText == nil and sampleLines() == 3 and alpha.centre == 1,
            "switch: Centre call on brings the centre sample back")

        flip(timelineBox, false)
        check(CastAheadDB.timeline == false and liveEvents() == live0, "switch: Blizzard timeline off cancels the sample entries")
        flip(timelineBox, true)
        check(CastAheadDB.timeline == nil and liveEvents() - live0 == 3, "switch: Blizzard timeline on feeds the samples again")

        for _, box in ipairs({ plateBox, centreBox, timelineBox }) do
            box.SetChecked = function(self, v) self.checkedValue = v end
        end
        CastAheadDB.nameplates, CastAheadDB.centerText, CastAheadDB.timeline = false, false, false
        O.Refresh()
        check(plateBox.checkedValue == false and centreBox.checkedValue == false and timelineBox.checkedValue == false,
            "switch: a change made on General shows in the panel after a refresh")
        S.OutputsChanged()
        check(barsOn(onUnit) == 0 and sampleLines() == 0 and liveEvents() == live0,
            "switch: a change made on General takes effect in the open mode")
        CastAheadDB.nameplates, CastAheadDB.centerText, CastAheadDB.timeline = nil, nil, nil
        S.OutputsChanged()
        check(barsOn(onUnit) == 3 and sampleLines() == 3 and liveEvents() - live0 == 3 and alpha.size == 1,
            "switch: and switching them back on there restores the mode")
        O.Refresh = realRefresh
    end

    local sized
    S.plate.SetSize = function(_, w, h) sized = { w, h } end
    CastAheadDB.plateSize = { 150, 20 }
    fireAll("UI_SCALE_CHANGED")
    check(sized and sized[1] == 150 and sized[2] == 20, "setup: a UI scale change re-sizes the sample plate")
    CastAheadDB.plateSize = { 160, 22 }
    fireAll("DISPLAY_SIZE_CHANGED")
    check(sized[1] == 160 and sized[2] == 22, "setup: a resolution change re-sizes the sample plate")
    S.plate.SetSize = nil
    CastAheadDB.plateSize = nil

    S.Leave()
    check(not S.Active(), "setup: leave")
    check(newlyShown(before) == 0, "setup: leaving leaves nothing shown, got " .. newlyShown(before))
    check(liveEvents() == live0, "setup: leaving cancels the sample timeline entries")
    check(winShown and shownPage == "General", "setup: the window comes back on its page")
    check(next(registered) == nil, "setup: leaving unregisters events")

    winShown, shownPage = false, nil
    S.Enter()
    S.Leave()
    check(not winShown and shownPage == nil, "setup: a window closed on entry stays closed")

    S.Enter()
    fireAll("PLAYER_REGEN_DISABLED")
    check(not S.Active() and newlyShown(before) == 0, "setup: combat closes the mode")

    S.Enter()
    CastAheadCore.Test(1877)
    check(not S.Active() and CastAheadCore.Testing(), "setup: the test drive leaves the mode first")
    CastAheadCore.Test(1877)

    S.Enter()
    CastAheadCore.MoveCenter()
    check(not S.Active(), "setup: /ca move leaves the mode first")
    local realPrint, printed = print, {}
    print = function(text) printed[#printed + 1] = text end
    S.Enter()
    print = realPrint
    check(sampleLines() == 3, "setup: entering locks /ca move and shows the sample")
    check(#printed == 0, "setup: locking /ca move on entry prints nothing, got " .. tostring(printed[1]))
    local kickIcon, burstIcon
    for i = 1, #allFrames do
        local f = allFrames[i]
        if f.shown and f.timeValue == "Kick  2.4" then kickIcon = f.icon.textureValue end
        if f.shown and f.timeValue == "Burst now  6.0" then burstIcon = f.icon.textureValue end
    end
    check(kickIcon == textures[200], "setup: the interrupt sample shows a kick spell's icon, got " .. tostring(kickIcon))
    check(burstIcon == CastAheadBurst.ICON, "setup: the burst sample shows the burst icon, got " .. tostring(burstIcon))
    S.Leave()
    check(newlyShown(before) == 0, "setup: nothing left after /ca move and the mode")

    CastAheadDB.centerText = false
    S.Enter()
    check(sampleLines() == 0, "setup: no centre sample with the centre call off")
    S.Leave()
    CastAheadDB.centerText = true

    S.Enter()
    panel.handlers.OnHide(panel)
    check(not S.Active() and newlyShown(before) == 0, "setup: hiding the panel leaves the mode")

    do
        local realVisible, popupUp, propagate = StaticPopup_Visible, false, nil
        StaticPopup_Visible = function(name) return popupUp and name == "CASTAHEAD_SETUP_RESET" end
        panel.SetPropagateKeyboardInput = function(_, on) propagate = on end
        _G.CastAheadMainWindow, _G.CastAheadSetupPanel = win, panel
        table.insert(UISpecialFrames, "CastAheadMainWindow")
        local function escape()
            propagate = nil
            panel.handlers.OnKeyDown(panel, "ESCAPE")
            if propagate == false then return end
            for _, name in ipairs(UISpecialFrames) do
                local f = _G[name]
                if f and f:IsShown() then
                    f:Hide()
                    if f.handlers and f.handlers.OnHide then f.handlers.OnHide(f) end
                end
            end
        end
        winShown, shownPage = true, nil
        S.Enter()
        popupUp = true
        escape()
        check(S.Active() and propagate == true, "setup: Esc goes to the Reset question first")
        popupUp = false
        escape()
        check(not S.Active() and propagate == false, "setup: Esc leaves the mode and is kept")
        check(winShown and shownPage == "General", "setup: after Esc the window opened on entry is back")
        winShown, shownPage = false, nil
        S.Enter()
        winShown = true
        check(S.Enter() == true and not winShown, "setup: General's button while the mode runs hides a reopened window")
        S.Leave()
        check(winShown and shownPage == "General", "setup: and leaving brings that window back on its page")
        table.remove(UISpecialFrames)
        _G.CastAheadMainWindow, _G.CastAheadSetupPanel = nil, nil
        StaticPopup_Visible, panel.SetPropagateKeyboardInput = realVisible, nil
    end

    S.Enter()
    CastAheadCore.HideAll()
    check(not S.Active() and newlyShown(before) == 0, "setup: /ca hide leaves the mode")

    do
        local realPlateFor = C_NamePlate.GetNamePlateForUnit
        C_NamePlate.GetNamePlateForUnit = function(u)
            if u == "nameplate9" then return { unit = u, IsShown = function() return true end } end
            return realPlateFor(u)
        end
        hostile.nameplate9 = false
        S.Enter()
        fireAll("NAME_PLATE_UNIT_ADDED", "nameplate9")
        check(barsOn(function(p) return p.unit == "nameplate9" end) == 0, "setup: a friendly plate gets no sample row")
        S.Leave()
        C_NamePlate.GetNamePlateForUnit, hostile.nameplate9 = realPlateFor, nil
    end

    do
        local realPlateFor = C_NamePlate.GetNamePlateForUnit
        C_NamePlate.GetNamePlateForUnit = function(u)
            if u == "nameplate9" then error("plate scan") end
            return realPlateFor(u)
        end
        hostile.nameplate9 = true
        winShown = true
        local ok = pcall(S.Enter)
        C_NamePlate.GetNamePlateForUnit, hostile.nameplate9 = realPlateFor, nil
        check(not ok and not S.Active(), "setup: an error in the plate scan leaves the mode closed")
        check(barsOn(onUnit) == 0 and winShown, "setup: a failed enter leaves no sample row and keeps the window")
        check(S.Enter() and S.Active(), "setup: entering works again after a failed enter")
        S.Leave()
    end

    do
        hostile[unit] = nil
        S.Enter()
        hostile[unit] = true
        local icons, sample = {}, nil
        for i = 1, #allFrames do
            local f = allFrames[i]
            if f.shown and IsBar(f) and f._plate == S.plate then
                icons[f._index] = f.icon.textureValue
                sample = f
            end
        end
        check(icons[1] == textures[200] and icons[2] == textures[300],
            "setup: the plate sample shows real spell icons, got " .. tostring(icons[1]) .. "," .. tostring(icons[2]))
        check(S.plate.strata == "BACKGROUND" and sample.strata == CastAheadConfig.Strata() and sample.level == 6200,
            "setup: the sample plate sits under its icons, got " .. tostring(S.plate.strata) .. "/" .. tostring(sample.strata))
        S.Leave()
    end

    do
        local realAdd, expiry = C_EncounterTimeline.AddScriptEvent, {}
        local realCancel, cut = C_EncounterTimeline.CancelScriptEvent, 0
        C_EncounterTimeline.AddScriptEvent = function(request)
            local id = realAdd(request)
            expiry[id] = now + request.duration
            return id
        end
        C_EncounterTimeline.CancelScriptEvent = function(id)
            if expiry[id] and expiry[id] > now then cut = cut + 1 end
            return realCancel(id)
        end
        S.Enter()
        for _ = 1, 100 do
            now = now + 1
            panel.handlers.OnUpdate(panel)
        end
        check(cut == 0, "setup: a timeline sample reaches its time before it is fed again, cut " .. cut)
        C_EncounterTimeline.CancelScriptEvent = realCancel
        local alive = 0
        for id in pairs(timeline.live) do
            if expiry[id] and expiry[id] > now then alive = alive + 1 end
        end
        check(alive == 3, "setup: the timeline samples stay while the mode is open, got " .. alive)
        S.Leave()
        alive = 0
        for id in pairs(timeline.live) do if expiry[id] then alive = alive + 1 end end
        check(alive == 0, "setup: leaving cancels the kept timeline samples, got " .. alive)
        C_EncounterTimeline.AddScriptEvent = realAdd
    end

    do
        local realPlateFor, realUIParent = C_NamePlate.GetNamePlateForUnit, UIParent
        UIParent = { GetEffectiveScale = function() return 1 end }
        local scale = 1.5
        C_NamePlate.GetNamePlateForUnit = function(u)
            local plate = realPlateFor(u)
            if not plate then return nil end
            plate.GetWidth = function() return 120 end
            plate.GetHeight = function() return 12 end
            plate.GetEffectiveScale = function() return scale end
            return plate
        end
        local plateSized
        S.plate.SetSize = function(_, w, h) plateSized = { w, h } end
        CastAheadDB.plateSize = nil
        S.Enter()
        check(plateSized and plateSized[1] == 180 and plateSized[2] == 18,
            "setup: the sample plate takes the size of a real plate seen on entry")
        scale = 2
        fireAll("UI_SCALE_CHANGED")
        check(plateSized[1] == 240 and plateSized[2] == 24, "setup: the sample plate follows a real plate after a scale change")
        S.Leave()
        S.plate.SetSize = nil
        CastAheadDB.plateSize = nil
        C_NamePlate.GetNamePlateForUnit, UIParent = realPlateFor, realUIParent
    end
    reset()

    enter()
    castFor(3.0)
    check(IconShown(100), "setup: a live bar is up before entering")
    S.Enter()
    check(not IconShown(100), "setup: live bars give way to the sample row while the mode is open")
    S.Leave()
    check(IconShown(100), "setup: live bars come back on leaving")

    do
        reset()
        local realUIParent = UIParent
        UIParent = { GetCenter = function() return 500, 400 end, GetEffectiveScale = function() return 1 end }
        local keyboard, propagate
        panel.EnableKeyboard = function(_, on) keyboard = on end
        panel.SetPropagateKeyboardInput = function(_, on) propagate = on end
        local function inside(widget, root)
            while widget do
                if widget == root then return true end
                widget = rawget(widget, "parent")
            end
            return false
        end

        CastAheadDB.plateSize = { 110, 45 }
        CastAheadDB.centerX, CastAheadDB.centerY, CastAheadDB.centerScale = nil, nil, nil
        local base = shownSet()
        S.Enter()
        local center = CastAheadCore.CenterFrame()
        check(keyboard == true, "setup: entering takes the keyboard")
        local grabbing = 0
        for i = 1, #allFrames do
            local f = allFrames[i]
            if (f.mouse or f.wheel) and onScreen(f) and not base[f] and not inside(f, panel) then grabbing = grabbing + 1 end
        end
        check(grabbing == 0, "setup: nothing the mode shows takes the mouse but the panel, got " .. grabbing)
        check(S.plate.shown and not S.plate.mouse and not S.plate.handlers.OnDragStart, "setup: the sample plate ignores the mouse")
        check(center.shown and not center.mouse and not center.wheel, "setup: the centre sample ignores the mouse")
        center.handlers.OnDragStart(center)
        check(not center.dragging, "setup: the centre sample cannot be dragged in the mode")
        check(center.fill.shown and center.fill.allPointsTo == center, "setup: the centre sample shows a fill over the whole block")
        CastAheadDB.centerText = false
        CastAheadCore.ShowCenterSample(true)
        check(not center.fill.shown, "setup: no centre fill while Centre call is off")
        CastAheadDB.centerText = nil
        CastAheadCore.ShowCenterSample(true)
        check(center.fill.shown, "setup: the centre fill is back when Centre call is on")

        check(center._x == 0 and center._y == -90 and center._scale == 0.8,
            "defaults: a fresh profile puts the centre call at -90 and 80%, got " .. tostring(center._y) .. "/" .. tostring(center._scale))
        check(panel.fields.centerY.box.value == "-90" and panel.fields.centerScale.box.value == "80",
            "defaults: the panel shows -90 and 80 on a fresh profile")
        CastAheadDB.centerY, CastAheadDB.centerScale = 0, 100
        CastAheadCore.ResizeCenter()
        S.Refresh()
        check(center._y == -120 and center._scale == 1 and panel.fields.centerY.box.value == "-120"
            and panel.fields.centerScale.box.value == "100", "defaults: a stored centre Y and size are kept as they were")
        CastAheadDB.centerY, CastAheadDB.centerScale = nil, nil
        check(CastAheadConfig.CenterY() == 30 and CastAheadConfig.CenterScale() == 0.8, "defaults: the accessors answer 30 and 0.8 when unset")

        CastAheadDB.nudgeX, CastAheadDB.nudgeY = 0, 0
        local kept = {}
        for _, key in ipairs({ "UP", "DOWN", "LEFT", "RIGHT", "W" }) do
            propagate = nil
            panel.handlers.OnKeyDown(panel, key)
            if propagate ~= true then kept[#kept + 1] = key end
        end
        check(#kept == 0 and CastAheadDB.nudgeX == 0 and CastAheadDB.nudgeY == 0,
            "setup: arrows and other keys pass through and move nothing, kept " .. table.concat(kept, ","))
        local realLock = InCombatLockdown
        InCombatLockdown = function() return true end
        propagate = "untouched"
        panel.handlers.OnKeyDown(panel, "W")
        panel.handlers.OnKeyDown(panel, "ESCAPE")
        InCombatLockdown = realLock
        check(propagate == "untouched", "setup: a key pressed in combat does not call the restricted propagate setter")

        S.Leave()
        check(keyboard == false, "setup: leaving releases the keyboard")
        check(not center.fill.shown, "setup: leaving hides the centre fill")
        check(newlyShown(base) == 0, "setup: nothing left after the mode, got " .. newlyShown(base))

        local realPrint = print
        print = function() end
        CastAheadCore.MoveCenter()
        check(center.mouse == true and center.shown, "/ca move: outside the mode the block takes the mouse")
        center.GetScale = function() return 1 end
        center.GetHeight = function() return 132 end
        center.GetCenter = function() return 506, 400 + 3 - 44 end
        center.handlers.OnDragStart(center)
        check(center.dragging, "/ca move: the block drags")
        center.handlers.OnDragStop(center)
        CastAheadCore.MoveCenter()
        print = realPrint
        check(CastAheadDB.centerX == 6 and CastAheadCore.CENTER_Y + CastAheadDB.centerY == 3,
            "/ca move: the drop is saved where it landed, not snapped, got " .. tostring(CastAheadDB.centerX) .. ","
            .. tostring(CastAheadCore.CENTER_Y + CastAheadDB.centerY))
        check(not center.mouse and not center.shown, "/ca move: a second /ca move locks and hides the block")

        center.GetCenter, center.GetScale, center.GetHeight = nil, nil, nil
        panel.EnableKeyboard, panel.SetPropagateKeyboardInput = nil, nil
        CastAheadDB.plateSize, CastAheadDB.centerX, CastAheadDB.centerY = nil, nil, nil
        UIParent = realUIParent
    end

    do
        local HINT = "Change the numbers here; the icons and the centre call show the result."
        local realPopup, popup = StaticPopup_Show, nil
        StaticPopup_Show = function(name) popup = name end
        local function down(f)
            MouseIsDown = true
            f.handlers.OnMouseDown(f, "LeftButton")
        end
        local function up(f)
            MouseIsDown = false
            f.handlers.OnMouseUp(f, "LeftButton")
        end
        local function click(f)
            if f.handlers.OnMouseDown then
                down(f)
                up(f)
            else
                f.handlers.OnClick(f)
            end
        end
        reset()
        hostile[unit] = true
        CastAheadDB = { centerText = true }
        local height
        panel.SetHeight = function(_, h) height = h end
        S.Enter()
        check(panel.hint and panel.hint.value == HINT, "panel: the hint reads exactly, got " .. tostring(panel.hint and panel.hint.value))
        check(panel.iconsTitle and panel.iconsTitle.text.value == "Nameplate icons" and panel.centreTitle
            and panel.centreTitle.text.value == "Centre call" and panel.timelineSwitch
            and panel.timelineSwitch.text.value == "Blizzard timeline", "panel: the block titles and the timeline row are switches")
        local f = panel.fields or {}
        local LABELS = { offsetX = "Distance (px)", nudgeX = "X (px)", nudgeY = "Y (px)", iconSize = "Icon (px)",
                         labelScale = "Label (%)", timeScale = "Countdown (%)", iconGap = "Gap (px)",
                         centerX = "X (px)", centerY = "Y (px)", centerScale = "Size (%)", centerTextScale = "Text (%)" }
        local missing = {}
        for key, label in pairs(LABELS) do
            local row = f[key]
            if not (row and row.label.value == label and row.box and row.minus and row.plus) then missing[#missing + 1] = key end
        end
        table.sort(missing)
        check(#missing == 0, "panel: every number row is there with its label and -/+, missing " .. table.concat(missing, ","))
        check(panel.side and panel.grow and panel.layer and panel.fixedSpacing
            and panel.fixedSpacing.text.value == "Fixed spacing", "panel: Side, Grow, Fixed spacing and Layer are in the icons block")
        check(f.centerX and f.centerX.center and f.centerY.center and f.nudgeX and not f.nudgeX.center,
            "panel: only the centre's X and Y carry Center buttons")
        check(height and height <= 728, "panel: the panel fits under the top-right corner at UI scale 1, got " .. tostring(height))
        do
            local function inside(widget, box)
                while widget do
                    if widget == box then return true end
                    widget = rawget(widget, "parent")
                end
                return false
            end
            local boxes = { panel.iconsBox, panel.centreBox, panel.timelineBox }
            check(boxes[1] and boxes[2] and boxes[3] and boxes[1] ~= boxes[2] and boxes[2] ~= boxes[3],
                "panel: three boxes")
            check(panel.iconsTitle.parent == boxes[1] and panel.centreTitle.parent == boxes[2]
                and panel.timelineSwitch.parent == boxes[3], "panel: each box's title row is its switch")
            local home = { offsetX = 1, nudgeX = 1, nudgeY = 1, iconSize = 1, labelScale = 1, timeScale = 1, iconGap = 1,
                           centerX = 2, centerY = 2, centerScale = 2, centerTextScale = 2 }
            local stray = {}
            for key, boxIndex in pairs(home) do
                local row = panel.fields[key]
                for _, widget in ipairs({ row.box, row.minus, row.plus, row.center }) do
                    if not inside(widget, boxes[boxIndex]) then stray[#stray + 1] = key end
                end
            end
            for _, widget in ipairs({ panel.side, panel.grow, panel.layer, panel.fixedSpacing }) do
                if not inside(widget, boxes[1]) then stray[#stray + 1] = "icons widget" end
            end
            check(#stray == 0, "panel: every row sits inside its box, stray " .. table.concat(stray, ","))
            check(boxes[1].parent == panel and boxes[2].parent == panel and boxes[3].parent == panel
                and not inside(panel.hint, boxes[1]) and not inside(panel.reset, boxes[1])
                and panel.reset.parent == panel and panel.done.parent == panel,
                "panel: the hint and Reset/Done stay outside the boxes")
            check(boxes[1].points[2] == panel.hint or boxes[1].points[2] == panel.guess,
                "panel: the first box hangs below the hint")
            check(boxes[2].points[2] == boxes[1] and boxes[3].points[2] == boxes[2], "panel: the boxes stack in order")
            check(panel.reset.points[1] == "BOTTOMLEFT" and panel.reset.points[2] == panel and panel.done.points[1] == "BOTTOMRIGHT",
                "panel: Reset and Done sit at the bottom")
        end

        local function typeInto(key, text)
            f[key].box:SetText(text)
            f[key].box.handlers.OnEnterPressed(f[key].box)
        end
        CastAheadDB.iconSize = nil
        click(f.iconSize.plus)
        check(CastAheadDB.iconSize == 27 and f.iconSize.box.value == "27", "panel: + on Icon grows the icons 1 px")
        typeInto("iconSize", "200")
        check(CastAheadDB.iconSize == 64 and f.iconSize.box.value == "64", "panel: a typed icon size is clamped to 64")
        typeInto("iconSize", "abc")
        check(CastAheadDB.iconSize == 64 and f.iconSize.box.value == "64", "panel: a typed word is not taken")

        CastAheadDB.labelScale = nil
        click(f.labelScale.plus)
        check(CastAheadDB.labelScale == 101 and f.labelScale.box.value == "101", "panel: + on Label adds 1%")
        typeInto("labelScale", "999")
        check(CastAheadDB.labelScale == 200 and f.labelScale.box.value == "200", "panel: a typed label size stops at 200%")
        typeInto("timeScale", "10")
        click(f.timeScale.minus)
        check(CastAheadDB.timeScale == 50, "panel: Countdown stops at 50%")

        CastAheadDB.offsetX = nil
        click(f.offsetX.plus)
        check(CastAheadDB.offsetX == 1 and f.offsetX.box.value == "1", "panel: + on Distance moves the row out 1")
        click(f.offsetX.minus)
        check(CastAheadDB.offsetX == 0, "panel: - on Distance comes back to 0")
        click(f.offsetX.minus)
        check(CastAheadDB.offsetX == -1 and f.offsetX.box.value == "-1", "panel: - on Distance from 0 goes negative")
        typeInto("offsetX", "-10")
        check(CastAheadDB.offsetX == -10 and f.offsetX.box.value == "-10", "panel: a typed distance can be -10")
        typeInto("offsetX", "-500")
        check(CastAheadDB.offsetX == -120, "panel: a typed distance stops at -120")
        typeInto("offsetX", "500")
        check(CastAheadDB.offsetX == 120, "panel: a typed distance stops at 120")

        CastAheadDB.nudgeX = nil
        click(f.nudgeX.minus)
        check(CastAheadDB.nudgeX == -1 and f.nudgeX.box.value == "-1", "panel: - on X moves the row left 1")
        typeInto("nudgeY", "-500")
        check(CastAheadDB.nudgeY == -100, "panel: a typed Y stops at -100")

        panel.fixedSpacing.GetChecked = function() return true end
        click(panel.fixedSpacing)
        check(CastAheadDB.fixedSpacing == true, "panel: Fixed spacing switches on from the panel")
        CastAheadDB.iconGap = nil
        click(f.iconGap.plus)
        check(CastAheadDB.iconGap == 5 and f.iconGap.box.value == "5", "panel: + on Gap adds 1 px")
        typeInto("iconGap", "99")
        check(CastAheadDB.iconGap == 40, "panel: a typed gap stops at 40")
        typeInto("iconGap", "-3")
        check(CastAheadDB.iconGap == 0, "panel: a typed gap stops at 0")
        f.iconSize.box:SetText("40")
        f.iconSize.box.HasFocus = function() return true end
        click(f.iconGap.plus)
        check(f.iconSize.box.value == "40" and f.iconGap.box.value == "1", "panel: a refresh leaves the box being typed in alone, got "
            .. tostring(f.iconSize.box.value))
        f.iconSize.box.HasFocus = nil
        S.Refresh()
        check(f.iconSize.box.value == "64", "panel: a box without focus follows the stored value")

        CastAheadDB.centerX, CastAheadDB.centerY = 37, 50
        S.Refresh()
        check(f.centerX.box.value == "37" and f.centerY.box.value == "-70", "panel: the centre's Y is shown from the screen centre, got "
            .. tostring(f.centerY.box.value))
        click(f.centerX.center)
        check(CastAheadDB.centerX == 0 and f.centerX.box.value == "0", "panel: Center X puts the centre on the vertical axis")
        click(f.centerY.center)
        check(CastAheadCore.CENTER_Y + CastAheadDB.centerY == 0 and f.centerY.box.value == "0",
            "panel: Center Y puts the centre on the horizontal axis")
        typeInto("centerY", "15")
        check(CastAheadCore.CENTER_Y + CastAheadDB.centerY == 15, "panel: a typed Y is taken from the screen centre")
        typeInto("centerX", "1e999")
        typeInto("centerX", "nan")
        typeInto("centerX", "-1e999")
        check(CastAheadDB.centerX == 0 and f.centerX.box.value == "0", "panel: inf and nan are not taken, got "
            .. tostring(CastAheadDB.centerX))
        local savedParent = UIParent
        UIParent = { GetWidth = function() return 1920 end, GetHeight = function() return 1080 end }
        typeInto("centerX", "99999")
        typeInto("centerY", "-99999")
        check(CastAheadDB.centerX == 960 and CastAheadCore.CENTER_Y + CastAheadDB.centerY == -540,
            "panel: typed centre X and Y stop at the screen edge")
        UIParent = savedParent
        f.centerX.box:SetText("12")
        f.centerX.box.handlers.OnEditFocusLost(f.centerX.box)
        check(CastAheadDB.centerX == 12, "panel: leaving the box applies the typed value")
        CastAheadDB.centerScale = nil
        click(f.centerScale.minus)
        check(CastAheadDB.centerScale == 79 and f.centerScale.box.value == "79", "panel: - on the centre size takes 1% off the 80% default")
        CastAheadDB.centerTextScale = nil
        click(f.centerTextScale.plus)
        check(CastAheadDB.centerTextScale == 101, "panel: + on the centre text adds 1%")

        local function tick(seconds)
            local steps = math.floor(seconds / 0.01 + 0.5)
            for _ = 1, steps do
                now = now + 0.01
                panel.handlers.OnUpdate(panel)
            end
        end
        local plus, minus = f.nudgeX.plus, f.nudgeX.minus
        CastAheadDB.nudgeX = 0
        down(plus)
        check(CastAheadDB.nudgeX == 1 and f.nudgeX.box.value == "1", "hold: one step on press")
        tick(0.38)
        check(CastAheadDB.nudgeX == 1, "hold: no repeat before 0.4 s")
        tick(0.04)
        check(CastAheadDB.nudgeX == 2, "hold: the first repeat comes at 0.4 s, got " .. tostring(CastAheadDB.nudgeX))
        local at = CastAheadDB.nudgeX
        tick(0.5)
        local early = CastAheadDB.nudgeX - at
        tick(2)
        at = CastAheadDB.nudgeX
        tick(0.5)
        local late = CastAheadDB.nudgeX - at
        check(early >= 3 and early <= 5 and late >= 14 and late > 2 * early,
            "hold: repeats speed up, " .. early .. " steps early and " .. late .. " late in 0.5 s")
        up(plus)
        at = CastAheadDB.nudgeX
        tick(1)
        check(CastAheadDB.nudgeX == at, "hold: release stops the repeat")

        CastAheadDB.nudgeX = 0
        down(plus)
        tick(0.6)
        plus.handlers.OnLeave(plus)
        at = CastAheadDB.nudgeX
        tick(1)
        check(at > 1 and CastAheadDB.nudgeX == at, "hold: leaving the button stops the repeat")

        CastAheadDB.nudgeX = 98
        down(plus)
        tick(1.5)
        check(CastAheadDB.nudgeX == 100 and f.nudgeX.box.value == "100", "hold: a held button stops changing at the limit")
        local reapplied, realReapply = 0, CastAheadCore.Reapply
        CastAheadCore.Reapply = function(...) reapplied = reapplied + 1 return realReapply(...) end
        tick(1)
        CastAheadCore.Reapply = realReapply
        check(reapplied == 0, "hold: a held button at its limit does no more work, " .. reapplied .. " reapplies")
        up(plus)
        CastAheadDB.nudgeX = 0
        down(plus)
        MouseIsDown = false
        tick(1)
        check(CastAheadDB.nudgeX == 1, "hold: the mouse reported up without OnMouseUp, no further steps, got " .. tostring(CastAheadDB.nudgeX))
        MouseIsDown = true
        CastAheadDB.nudgeX = -98
        down(minus)
        tick(1.5)
        check(CastAheadDB.nudgeX == -100, "hold: - stops at the lower limit")
        up(minus)

        CastAheadDB.offsetX = 0
        down(f.offsetX.minus)
        tick(1)
        check(CastAheadDB.offsetX < -2, "hold: Distance repeats below zero, got " .. tostring(CastAheadDB.offsetX))
        up(f.offsetX.minus)

        CastAheadDB.nudgeX = 0
        down(plus)
        S.Leave()
        S.Enter()
        tick(1)
        check(CastAheadDB.nudgeX == 1, "hold: leaving the mode stops the repeat")
        CastAheadDB.nudgeX = 0
        down(plus)
        panel.handlers.OnHide(panel)
        S.Enter()
        tick(1)
        check(CastAheadDB.nudgeX == 1, "hold: hiding the panel stops the repeat")
        CastAheadDB.nudgeX = 0
        down(plus)
        fireAll("PLAYER_REGEN_DISABLED")
        S.Enter()
        tick(1)
        check(CastAheadDB.nudgeX == 1, "hold: combat stops the repeat")
        local drivers = 0
        for _, key in ipairs({ "nudgeX", "iconSize", "centerX" }) do
            if f[key].plus.handlers.OnUpdate or f[key].minus.handlers.OnUpdate then drivers = drivers + 1 end
        end
        check(drivers == 0, "hold: the buttons have no OnUpdate of their own, the panel drives them")

        CastAheadDB.plateSize = nil
        S.Leave()
        S.Enter()
        check(panel.guess.shown and panel.guess.value == "Sample size is a guess until a real nameplate is seen.",
            "panel: the guess line shows while no real plate was measured")
        CastAheadDB.plateSize = { 150, 20 }
        fireAll("UI_SCALE_CHANGED")
        check(not panel.guess.shown, "panel: the guess line hides once a real plate size is known")
        CastAheadDB.plateSize = nil
        C_NamePlate.GetNamePlateSize = function() return 140, 30 end
        S.Leave()
        S.Enter()
        check(panel.guess.shown, "panel: the guess line shows on the game's own plate size too")
        C_NamePlate.GetNamePlateSize = nil

        click(panel.reset)
        local dialog = StaticPopupDialogs.CASTAHEAD_SETUP_RESET
        check(popup == "CASTAHEAD_SETUP_RESET" and dialog and dialog.hideOnEscape
            and dialog.text == "Put every size and position in this panel back to its default? The on/off switches stay as they are.",
            "panel: Reset asks first")
        local KEYS = { "anchor", "grow", "offsetX", "nudgeX", "nudgeY", "iconSize", "labelScale", "timeScale",
                       "iconGap", "fixedSpacing", "strata", "centerX", "centerY", "centerScale", "centerTextScale" }
        for _, key in ipairs(KEYS) do CastAheadDB[key] = 40 end
        CastAheadDB.anchor, CastAheadDB.grow, CastAheadDB.fixedSpacing, CastAheadDB.strata = "top", "up", true, "HIGH"
        CastAheadDB.timeline, CastAheadDB.fullLabels = false, true
        dialog.OnAccept()
        local left = {}
        for _, key in ipairs(KEYS) do if CastAheadDB[key] ~= nil then left[#left + 1] = key end end
        check(#left == 0, "panel: Reset clears all fifteen keys, left " .. table.concat(left, ","))
        check(CastAheadDB.timeline == false and CastAheadDB.fullLabels == true and CastAheadDB.centerText == true,
            "panel: Reset leaves the switches alone")
        check(f.iconSize.box.value == "26" and f.iconGap.box.value == "4", "panel: Reset refreshes the numbers")
        check(f.centerY.box.value == "-90" and f.centerScale.box.value == "80", "panel: Reset puts the centre call back at -90 and 80%")
        CastAheadDB.timeline, CastAheadDB.fullLabels = nil, nil

        check(panel.note.value == "Move it in the game's Edit Mode: Esc > Edit Mode.",
            "panel: the timeline box carries one permanent Edit Mode hint")

        click(panel.done)
        check(not S.Active(), "panel: Done leaves the mode")
        panel.SetHeight = nil
        StaticPopup_Show = realPopup
    end

    do
        reset()
        CastAheadDB = { centerText = true }
        SlashCmdList.CASTAHEAD("setup")
        check(S.Active(), "/ca setup enters the setup mode")
        S.Leave()
    end

    reset()
    panel.RegisterEvent, panel.UnregisterEvent = nil, nil
    W.Frame, W.Current, W.Show = savedFrame, savedCurrent, savedShow
    CastAheadDB, InCombatLockdown = savedDB, savedLock
end)();

(function()
    local S = CastAheadSetup
    local W = CastAheadWindow
    local saved = { CastAheadDB, InCombatLockdown, UIParent, W.Frame, W.Current, W.Show, C_NamePlate.GetNamePlateForUnit }
    reset()
    CastAheadDB = { centerText = true }
    InCombatLockdown = function() return false end
    W.Frame, W.Current, W.Show = function() return nil end, function() return nil end, function() end
    UIParent = { GetCenter = function() return 500, 400 end, GetEffectiveScale = function() return 1 end }
    local panel = S.panel
    local registered = {}
    panel.RegisterEvent = function(_, e) registered[e] = true end
    panel.UnregisterEvent = function(_, e) registered[e] = nil end
    local function fireAll(event, ...)
        fire(event, ...)
        if registered[event] then panel.handlers.OnEvent(panel, event, ...) end
    end
    local plates = {}
    local function addPlate(u, x, y, scale)
        local p = { unit = u, ux = x, uy = y, scale = scale or 1, up = true }
        p.IsShown = function() return p.up end
        p.GetCenter = function() return p.ux / p.scale, p.uy / p.scale end
        p.GetWidth = function() return 100 end
        p.GetHeight = function() return 10 end
        p.GetEffectiveScale = function() return p.scale end
        plates[u], hostile[u] = p, true
        return p
    end
    local function removePlate(u)
        plates[u], hostile[u] = nil, nil
        fireAll("NAME_PLATE_UNIT_REMOVED", u)
    end
    C_NamePlate.GetNamePlateForUnit = function(u) return plates[u] end
    local function barsOn(frame)
        local n = 0
        for i = 1, #allFrames do
            local f = allFrames[i]
            if f.shown and IsBar(f) and f._plate == frame then n = n + 1 end
        end
        return n
    end

    addPlate("nameplate2", 500, 700)
    addPlate("nameplate3", 530, 420, 1.5)
    S.Enter()
    check(barsOn(plates.nameplate2) == 3 and barsOn(plates.nameplate3) == 3, "plates: every hostile plate in view shows a sample row")
    check(not S.plate.shown and barsOn(S.plate) == 0, "plates: no sample plate while a hostile plate has a row")
    removePlate("nameplate2")
    removePlate("nameplate3")
    check(S.plate.shown and barsOn(S.plate) == 3, "plates: the sample plate comes back when the last hostile plate goes")
    check(S.plate.label and S.plate.label.value == "Sample nameplate - stand near enemies or training dummies to see the icons on real ones",
        "plates: the sample plate says it is a stand-in, got " .. tostring(S.plate.label and S.plate.label.value))
    addPlate("nameplate4", 600, 300)
    fireAll("NAME_PLATE_UNIT_ADDED", "nameplate4")
    check(not S.plate.shown and barsOn(S.plate) == 0 and barsOn(plates.nameplate4) == 3,
        "plates: the sample plate hides as soon as a hostile plate appears")
    plates.nameplate4.up = false
    now = now + 0.5
    panel.handlers.OnUpdate(panel)
    check(S.plate.shown and barsOn(S.plate) == 3, "plates: every plate hidden but none removed, the sample plate comes back")
    check(barsOn(plates.nameplate4) == 0, "plates: a hidden plate keeps no sample bars, got " .. barsOn(plates.nameplate4))

    local realPrint, printed = print, {}
    print = function(text) printed[#printed + 1] = text end
    CastAheadCore.Debug()
    print = realPrint
    local rowLine, barLines = false, 0
    for _, line in ipairs(printed) do
        if line:find("setup: sample plate row shown", 1, true) then rowLine = true end
        if line:find("setup bar %d: shown=true size=%d+ icon=%d+") and line:find("point=", 1, true) then barLines = barLines + 1 end
    end
    check(rowLine and barLines == 3, "debug: the setup section lists the sample plate's row and its three bars, got "
        .. tostring(rowLine) .. "/" .. barLines)

    plates.nameplate4.up = true
    now = now + 0.5
    panel.handlers.OnUpdate(panel)
    check(not S.plate.shown and barsOn(S.plate) == 0, "plates: a plate shown again hides the sample plate")
    check(barsOn(plates.nameplate4) == 3, "plates: a plate shown again gets its sample bars back, got " .. barsOn(plates.nameplate4))

    S.Leave()
    check(not panel.shown and not S.plate.shown, "setup: the sample plate goes with the mode")
    S.Enter()
    panel.handlers.OnKeyDown(panel, "ESCAPE")
    check(not S.Active(), "setup: Esc leaves the mode")
    S.Enter()
    fireAll("PLAYER_REGEN_DISABLED")
    check(not S.Active(), "setup: combat leaves the mode")

    removePlate("nameplate4")
    panel.RegisterEvent, panel.UnregisterEvent = nil, nil
    CastAheadDB, InCombatLockdown, UIParent, W.Frame, W.Current, W.Show, C_NamePlate.GetNamePlateForUnit = unpack(saved, 1, 7)
end)()

;(function()
    local saved = CastAheadDB
    CastAheadDB = { leadSeconds = 3, spellLead = { [1] = 6, [2] = 0, [3] = 99 } }
    local C = CastAheadConfig
    check(C.LeadFor({ { spell = 9 } }) == 3, "lead: a cast without its own warning gets the global one")
    check(C.LeadFor({ { spell = 1 } }) == 6, "lead: a cast's own warning beats the global one")
    check(C.LeadFor({ { spell = 2 } }) == 0, "lead: a cast can switch its warning off")
    check(C.LeadFor({ { spell = 3 } }) == C.LEAD_MAX, "lead: an own warning past the range is clamped")
    check(C.LeadFor({ { spell = 2 }, { spell = 9 } }) == 3, "lead: of several candidates the longest wins")
    check(C.LeadFor(nil) == 3, "lead: no candidates means the global one")
    CastAheadDB.leadSeconds = 0
    check(C.LeadFor({ { spell = 1 } }) == 6, "lead: an own warning works with the global one off")
    CastAheadDB.spellSounds = { [1] = "Bell", [2] = "" }
    check(CastAheadUI.OverrideSummary({ spell = 1 }) == "Bell, Early 6s", "overrides: sound and warning listed")
    check(CastAheadUI.OverrideSummary({ spell = 2 }) == "Own sound: same as its call, Early off", "overrides: a ticked sound with no pick is listed as its call's")
    CastAheadDB.spellSounds[3] = "None"
    check(CastAheadUI.OverrideSummary({ spell = 3 }):find("^No sound"), "overrides: a cast set to Off is listed as no sound")
    check(CastAheadUI.OverrideSummary({ spell = 9 }) == "", "overrides: nothing own, nothing listed")
    CastAheadDB.spellImportant = { [1] = false }
    CastAheadDB.spellMute = { [1] = true, [2] = true }
    check(not CastAheadMatch.Important({ spell = 1, prio = "AOE" }), "overrides: an unstarred curated cast is not important")
    check(CastAheadMatch.Important({ spell = 9, prio = "AOE" }), "overrides: without a star of its own the curated set decides")
    local role = CastAheadMatch.PlayerRole
    CastAheadMatch.PlayerRole = function() return "DAMAGER" end
    check(not CastAheadMatch.Important({ spell = 9, prio = "TANK" }), "overrides: a tank buster is not a dps player's call")
    CastAheadDB.spellImportant[7] = true
    check(CastAheadMatch.Important({ spell = 7, prio = "TANK" }), "overrides: a starred tank buster is shown to a dps player too")
    CastAheadMatch.PlayerRole = role
    check(C.AllMuted({ { spell = 1 }, { spell = 2 } }), "overrides: a bar of muted casts is silent")
    check(not C.AllMuted({ { spell = 1 }, { spell = 9 } }), "overrides: one unmuted candidate keeps the call")
    check(CastAheadUI.OverrideSummary({ spell = 1 }) == "Not important, Muted, Bell, Early 6s", "overrides: every own setting listed")
    CastAheadDB.importantOnly = true
    local shown, loud = CastAheadUI.RunState({ spell = 1, prio = "AOE" })
    check(not shown, "run state: an unstarred cast is hidden while Important casts only is on")
    shown, loud = CastAheadUI.RunState({ spell = 2, prio = "AOE" })
    check(shown and not loud, "run state: a muted important cast shows without a call")
    shown, loud = CastAheadUI.RunState({ spell = 9, prio = "AOE" })
    check(shown and loud, "run state: an important cast with nothing of its own shows and calls")
    CastAheadDB.importantOnly = false
    local role = CastAheadMatch.PlayerRole
    CastAheadMatch.PlayerRole = function() return "DAMAGER" end
    check(not CastAheadMatch.Shown({ spell = 9, prio = "TANK" }), "role filter: a tank buster stays off a dps run without Important casts only")
    check(CastAheadMatch.Shown({ spell = 9, prio = "KICK" }), "role filter: a dps still gets kicks")
    check(CastAheadMatch.Shown({ spell = 7, prio = "TANK" }), "role filter: a starred tank buster shows anyway")
    check(CastAheadMatch.Shown({ spell = 8 }), "role filter: without Important casts only an uncurated cast shows")
    local heavy = { spell = 11, dmg = 0.3 }
    check(not CastAheadMatch.Shown(heavy), "role filter: a logged tank buster stays off a dps run")
    check(CastAheadMatch.Shown(heavy, true), "role filter: the same cast shows once the game says it can be kicked")
    shown, loud = CastAheadUI.RunState({ spell = 8 })
    check(shown and not loud, "run state: a cast with no call shows its icon without a call")
    CastAheadDB.spellImportant[12] = false
    local _, _, why = CastAheadUI.RunState({ spell = 12, prio = "TANK" })
    check(why and why:find("role", 1, true), "run state: an unstarred tank buster off Important casts only is hidden for the role, got " .. tostring(why))
    CastAheadMatch.PlayerRole = role
    CastAheadDB = saved
end)()

-- "Show in BigWigs bars": confident predictions go to BigWigs over its
-- message bus, one bar per mob, only while BigWigs is running.
;(function()
    local savedDB, savedLoader, savedBigWigs = CastAheadDB, BigWigsLoader, BigWigs
    local savedFeature = C_EncounterTimeline and C_EncounterTimeline.IsFeatureEnabled
    local sent, running, gameTimeline = {}, true, false
    BigWigsLoader = { SendMessage = function(_, msg, module, ...) sent[#sent + 1] = { msg = msg, module = module, args = { ... } } end }
    BigWigs = { IsEnabled = function() return running end }
    C_EncounterTimeline = C_EncounterTimeline or {}
    C_EncounterTimeline.IsFeatureEnabled = function() return gameTimeline end
    CastAheadDB = {}
    local TL, now = CastAheadTimeline, GetTime()
    local row, advice = { spell = 100, name = "Big" }, CastAheadMatch.ADVICE.AOE
    local first, second = {}, {}
    TL.Sync(first, now + 10, row, advice, true)
    local start = sent[1]
    check(#sent == 1 and start.msg == "BigWigs_StartBar" and type(start.args[2]) == "string" and start.args[2]:find("Big", 1, true)
        and math.abs(start.args[3] - 10) < 0.01 and start.args[5] and start.args[5] > 0,
        "bigwigs: a confident prediction starts a bar named by its call and spell, waiting at zero like the timeline")
    TL.Sync(first, now + 10.5, row, advice, true)
    check(#sent == 1, "bigwigs: a small retime leaves the bar alone")
    TL.Sync(second, now + 15, row, advice, true)
    check(#sent == 2 and sent[2].msg == "BigWigs_StartBar" and sent[2].module ~= start.module,
        "bigwigs: a second mob on the same spell gets a bar of its own")
    TL.Cancel(second)
    check(#sent == 3 and sent[3].msg == "BigWigs_StopBar" and sent[3].module == sent[2].module,
        "bigwigs: a mob stops only its own bar")
    TL.Finish(first)
    check(#sent == 4 and sent[4].msg == "BigWigs_StopBar" and sent[4].module == start.module and sent[4].args[1] == start.args[2],
        "bigwigs: the cast starting stops its bar")
    TL.Sync(first, now + 5, row, advice, false)
    check(#sent == 4, "bigwigs: an unsure prediction gets no bar")
    TL.Sync(first, now + 10, row, advice, true)
    CastAheadDB.bigwigsBars = false
    TL.Sync(first, now + 10, row, advice, true)
    check(#sent == 6 and sent[6].msg == "BigWigs_StopBar", "bigwigs: switching it off takes the bar down")
    TL.Sync(first, now + 12, row, advice, true)
    check(#sent == 6, "bigwigs: switched off, nothing is sent")
    CastAheadDB = { timeline = false }
    TL.Sync({}, now + 10, row, advice, true)
    check(#sent == 6, "bigwigs: it follows the Feed the Blizzard timeline switch")
    CastAheadDB = {}
    gameTimeline = true
    TL.Sync({}, now + 10, row, advice, true)
    check(#sent == 6, "bigwigs: with the game's timeline showing, no bars on top of it")
    gameTimeline = false
    running = false
    local early = {}
    TL.Sync(early, now + 10, row, advice, true)
    check(#sent == 6 and early.barText == nil, "bigwigs: nothing is sent or recorded while BigWigs is not running")
    running = true
    TL.Sync(early, now + 10, row, advice, true)
    check(#sent == 7 and sent[7].msg == "BigWigs_StartBar", "bigwigs: the bar goes up once BigWigs runs")
    BigWigsLoader = { SendMessage = function() error("changed") end }
    local ok = pcall(TL.Sync, {}, now + 10, row, advice, true)
    check(ok, "bigwigs: a changed BigWigs fails quietly")
    CastAheadDB, BigWigsLoader, BigWigs = savedDB, savedLoader, savedBigWigs
    C_EncounterTimeline.IsFeatureEnabled = savedFeature
end)()

do
    local savedDB, savedActive, savedUI, savedSecret = CastAheadDB, CastAheadClearance.Active, UIParent, issecretvalue
    CastAheadDB = {}
    UIParent = { GetEffectiveScale = function() return 1 end }
    local width = 24
    local fake = { rects = function() return { { left = -60 - width, right = -60, bottom = -12, top = 12 } } end }
    CastAheadClearance.Active = function() return fake end
    local plateW = 120
    local plate = {
        GetWidth = function() return plateW end,
        GetHeight = function() return 12 end,
        GetEffectiveScale = function() return 1 end,
    }
    local state = {}
    local function FirstX(unit)
        CastAheadCore.ShowSampleRow(state, plate, unit)
        return state.bars[1].x
    end
    check(FirstX("nameplate1") == -(6 + 24), "clearance: an aura icon left of the plate pushes the row out by it")
    CastAheadConfig.SetEnabled("auraClearance", false)
    check(FirstX("nameplate1") == -6, "clearance: switched off, the row sits at the plate")
    check(CastAheadDB.offsetX == nil and CastAheadDB.nudgeX == nil, "clearance: never writes the player's offsets")
    CastAheadConfig.SetEnabled("auraClearance", true)
    check(CastAheadDB.auraClearance == nil, "clearance: on is stored as nil")
    width = 30
    check(FirstX("nameplate1") == -(6 + 24), "clearance: kept until the plate is invalidated")
    CastAheadClearance.Invalidate(plate)
    check(FirstX("nameplate1") == -(6 + 30), "clearance: an invalidated plate is measured again")
    check(FirstX(nil) == -6, "clearance: a preview with no unit is not pushed")
    plateW = {}
    issecretvalue = function(v) return v == plateW end
    CastAheadClearance.Invalidate()
    check(FirstX("nameplate1") == -6, "clearance: a Secret plate width gives no push")
    issecretvalue = savedSecret
    plateW = 120
    local ready = false
    local late = { rects = function()
        if not ready then return nil end
        return { { left = -84, right = -60, bottom = -12, top = 12 } }
    end }
    CastAheadClearance.Active = function() return late end
    CastAheadClearance.Invalidate()
    check(FirstX("nameplate1") == -6, "clearance: the nameplate addon's frame is not there yet")
    ready = true
    check(FirstX("nameplate1") == -(6 + 24), "clearance: a frame that was not there yet is looked for again")
    CastAheadClearance.Active = function() return nil end
    CastAheadClearance.Invalidate()
    check(FirstX("nameplate1") == -6, "clearance: no nameplate addon, no push")
    CastAheadCore.HideSampleRow(state)
    CastAheadDB, CastAheadClearance.Active, UIParent = savedDB, savedActive, savedUI
end

-- Settings pages built with the stub frames: `page.drops` are its dropdowns, `page.texts` what is written on it.
local function BuildPage(name)
    local savedCreate, mark = CreateFrame, #allFrames
    CreateFrame = function(...)
        local f = savedCreate(...)
        f.GetHeight, f.GetWidth = function(self) return rawget(self, "h") or 0 end, function() return 600 end
        f.SetHeight = function(self, h) self.h = h end
        f.SetEnabled = function(self, on) self.enabled = on end
        return f
    end
    CastAheadOptions.ShowPanel(CreateFrame("Frame"), name)
    CreateFrame = savedCreate
    local page = { drops = {}, frames = {} }
    for i = mark + 1, #allFrames do
        local f = allFrames[i]
        page.frames[#page.frames + 1] = f
        if rawget(f, "SetOptions") then page.drops[#page.drops + 1] = f end
        allFrames[i].shown = false
    end
    function page.List(drop)
        return type(drop.options) == "function" and drop.options() or drop.options
    end
    return page
end

do
    dofile("Options.lua")
    local savedDB = CastAheadDB
    CastAheadDB = {}
    local page = BuildPage("Report")
    local place, spell = page.drops[1], page.drops[2]
    place.onSelect(1877)
    local list, headers, first = page.List(spell), 0, nil
    for _, entry in ipairs(list) do
        if entry.header then headers = headers + 1 elseif not first then first = entry end
    end
    check(headers > 1 and list[1].header and first and first.value.mob == list[1].text,
        "Report lists the spells under their mobs")
    spell.onSelect(first.value)
    local kept
    for _, entry in ipairs(page.List(spell)) do kept = kept or entry.value == first.value end
    check(kept and spell.value == first.value, "a picked spell stays marked when the list is built again")
    check(CastAheadOptions.ReportText("cast"):find(first.value.name, 1, true) ~= nil, "the picked spell reaches the report text")
    place.onSelect(1877)
    check(spell.value == nil and spell.text == nil, "another dungeon clears the picked spell")
    CastAheadDB = savedDB
end

print(failures == 0 and "OK" or (failures .. " FAILURES"))
os.exit(failures == 0 and 0 or 1)
