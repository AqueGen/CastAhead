-- Copyright (c) 2026 AqueGen. All rights reserved. See LICENSE.
-- After an update the game loads new TOC files only on a client restart; a /reload
-- leaves Lists.lua out, and a half-built module would break every caller.
if not CastAheadLists then
    CastAheadSaves = nil
    return
end

CastAheadSaves = {}
local S = CastAheadSaves
local M = CastAheadMatch

local scheduled = {}
local lastFiredAt, lastCalledAt
local WARN_CLEAR = 1.5

function S.SpecID()
    if not (GetSpecialization and GetSpecializationInfo) then return nil end
    local index = GetSpecialization()
    return index and GetSpecializationInfo(index) or nil
end

local Known = CastAheadLists.Known

local store = CastAheadLists.New({
    dbKey = "saveButtons",
    shipped = function() return CastAheadSaveButtons end,
    keys = { "def" },
    specID = function() return S.SpecID() end,
    editSpecID = function() return S.ViewSpecID() end,
    onChange = function() S.Refresh() end,
})
S.Store = store

local function SpellReady(id)
    local get = C_Spell and C_Spell.GetSpellCooldownDuration
    if not get then return true end
    local ok, d = pcall(get, id, true)
    if not ok or not d or not d.HasSecretValues or d:HasSecretValues() then return true end
    local ok2, zero = pcall(d.IsZero, d)
    if not ok2 then return true end
    return zero == true
end

local useToItem = {}
local bagsPending = false
local memo = {}

function S.ListFor(spec) return store.ListFor(spec, "def") end
function S.List() return store.List("def") end

-- The Guide pages can read any spec of any class without the
-- player changing spec; calls and lists still follow the real one.
local viewSpec, viewClass

function S.SetViewSpec(spec)
    viewSpec = spec
    if spec == nil then viewClass = nil end
end

function S.OwnClassID()
    return UnitClass and select(3, UnitClass("player")) or nil
end

function S.SetViewClass(classID)
    viewClass = classID ~= S.OwnClassID() and classID or nil
    viewSpec = viewClass and GetSpecializationInfoForClassID and GetSpecializationInfoForClassID(viewClass, 1) or nil
end

function S.ViewClassID() return viewClass or S.OwnClassID() end

function S.ViewSpecID()
    local own = S.SpecID()
    if viewSpec and viewSpec ~= own then return viewSpec end
    return own
end

function S.ViewRole()
    local spec = S.ViewSpecID()
    if spec and spec == S.SpecID() then
        local index = GetSpecialization and GetSpecialization()
        return index and GetSpecializationRole and GetSpecializationRole(index) or nil
    end
    return spec and GetSpecializationInfoByID and select(5, GetSpecializationInfoByID(spec)) or nil
end

function S.ScanBags()
    if InCombatLockdown and InCombatLockdown() then bagsPending = true return end
    bagsPending = false
    wipe(memo)
    wipe(useToItem)
    if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemID
        and C_Item and C_Item.GetItemSpell) then return end
    for bag = 0, 5 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local item = C_Container.GetContainerItemID(bag, slot)
            if item then
                local _, use = C_Item.GetItemSpell(item)
                if use then
                    local items = useToItem[use] or {}
                    useToItem[use] = items
                    local seen = false
                    for _, known in ipairs(items) do seen = seen or known == item end
                    if not seen then items[#items + 1] = item end
                end
            end
        end
    end
end

local function ItemFor(use)
    local items = useToItem[use]
    if not items then return nil end
    if C_Item and C_Item.GetItemCount then
        for _, item in ipairs(items) do
            if (C_Item.GetItemCount(item) or 0) > 0 then return item end
        end
    end
    return items[1]
end

local function SpellTexture(id)
    return C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id) or nil
end

function S.BagsPending() return bagsPending end

local function ItemReady(item)
    if not (C_Item and C_Item.GetItemCount and (C_Item.GetItemCount(item) or 0) > 0) then return false end
    local start, duration, enable = 0, 0, true
    if C_Item.GetItemCooldown then start, duration, enable = C_Item.GetItemCooldown(item) end
    if enable == false then return false end
    return (start or 0) == 0 or (start + (duration or 0)) <= GetTime()
end

local function Collect(list, out)
    local resolved = false
    for _, e in ipairs(list) do
        if type(e) == "number" then
            if Known(e) then
                resolved = true
                if SpellReady(e) then out[#out + 1] = { kind = "spell", id = e, icon = SpellTexture(e) } end
            end
        elseif type(e) == "table" and e.use then
            local item = ItemFor(e.use)
            resolved = resolved or item ~= nil
            if item and ItemReady(item) then
                out[#out + 1] = { kind = "item", id = item, use = e.use, icon = C_Item.GetItemIconByID and C_Item.GetItemIconByID(item) }
            end
        end
    end
    return resolved
end

local function Available(key)
    local stamp = GetTime()
    local hit = memo[key]
    if hit and hit.stamp == stamp then return hit.list, hit.resolved end
    local out = {}
    local list = store.List(key)
    local resolved = Collect(list, out)
    if not resolved and #list > 0 then
        local shipped = store.Shipped(S.SpecID(), key)
        if shipped ~= list then resolved = Collect(shipped, out) end
    end
    memo[key] = { stamp = stamp, list = out, resolved = resolved }
    return out, resolved
end

function S.Available() return (Available("def")) end

M.HasButton = function() return select(2, Available("def")) end

local firstMemo = setmetatable({}, { __mode = "k" })
function S.FirstAvailable(list)
    local stamp = GetTime()
    local hit = firstMemo[list]
    if hit and hit.stamp == stamp then return hit.first end
    local out = {}
    Collect(list, out)
    firstMemo[list] = { stamp = stamp, first = out[1] }
    return out[1]
end

S.ItemFor = ItemFor

function S.ParseEntry(text, list) return store.ParseEntry(text, list) end
function S.SetList(size, list) return store.SetList(size, list) end
function S.Shift(size, index, step) return store.Shift(size, index, step) end
function S.Catalogue(spec) return store.Catalogue(spec) end
function S.Addable(size) return store.Addable(size) end
function S.ResetSpec() return store.ResetSpec() end

if StaticPopupDialogs then
    StaticPopupDialogs.CASTAHEAD_RESET_SAVES = {
        text = "Reset the Defensive list for this specialization to the defaults?",
        button1 = YES or "Yes",
        button2 = NO or "No",
        OnAccept = function()
            S.ResetSpec()
            if CastAheadOptions and CastAheadOptions.RefreshDefensives then CastAheadOptions.RefreshDefensives() end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

function S.Fits(e, row)
    local limit = e.kind == "spell" and CastAheadButtonLimits and CastAheadButtonLimits[e.id]
    if not (limit and row) then return true end
    if limit == "aoe" then return row.aoe ~= false end
    local school = row.school
    if not school then return true end
    if limit == "physical" then return school == 1 end
    return school ~= 1
end

local LIST = { DEFENSIVE = "def", BUSTER = "def" }
local NO_ICONS = {}
local function FitsAny(e, rows)
    if #rows == 0 then return true end
    for _, row in ipairs(rows) do
        if S.Fits(e, row) then return true end
    end
    return false
end

S.REACTION = 0.5
S.MARGIN = 1.0

local function Duration(e)
    local d = CastAheadSaveDurations
    return d and d[e.kind == "spell" and e.id or e.use] or nil
end

function S.PickSave(rows, span)
    local first
    for _, e in ipairs((Available("def"))) do
        if FitsAny(e, rows) then
            local d = Duration(e)
            if d and d >= span + S.REACTION then
                e.duration = d
                return e
            end
            first = first or e
        end
    end
    if first then first.duration = Duration(first) end
    return first
end

function S.Icons(advice, spellOrCandidates)
    local key = advice and LIST[advice.key]
    if not key then return NO_ICONS end
    local rows, span = {}, nil
    local hits = spellOrCandidates
    for _, h in ipairs(type(hits) == "table" and hits or { hits }) do
        local row = M.SaveRow(type(h) == "table" and h.spell or h)
        if row then rows[#rows + 1] = row end
        span = span or type(h) == "table" and h.span or nil
    end
    local picked = span and S.PickSave(rows, span)
    local out = { picked and picked.icon or nil }
    for _, e in ipairs((Available(key))) do
        if e.icon and e ~= picked and FitsAny(e, rows) then out[#out + 1] = e.icon end
        if #out == 3 then break end
    end
    return out
end

local function Wins(row)
    local advice = M.Beats(row)
    return advice and advice.key or nil
end

-- Another spec's buttons have no cooldown to read, so they all count as
-- available: the view is for reading, not for pressing.
local function ViewButtons(spec)
    local own = spec == S.SpecID()
    local ready = {}
    if own then
        for _, e in ipairs(S.Available()) do ready[e.kind .. e.id] = true end
    end
    local out = {}
    for _, e in ipairs(S.ListFor(spec)) do
        if type(e) == "number" then
            out[#out + 1] = { kind = "spell", id = e, available = not own or ready["spell" .. e] == true,
                icon = SpellTexture(e) }
        elseif type(e) == "table" and e.use then
            local item = ItemFor(e.use)
            local icon = item and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(item)
            out[#out + 1] = { kind = "item", id = item, use = e.use,
                available = not own or item ~= nil and ready["item" .. item] == true,
                icon = icon or SpellTexture(e.use) }
        end
    end
    return out
end

local function ViewOrder(a, b)
    if (a.boss == "") ~= (b.boss == "") then return a.boss ~= "" end
    if a.boss ~= b.boss then return a.boss < b.boss end
    if a.name ~= b.name then return a.name < b.name end
    return a.id < b.id
end

local NO_CADENCE = {}
local function BossCadence(id)
    return CastAheadBossCadence and CastAheadBossCadence[id] or NO_CADENCE
end

local function FitsRow(buttons, row)
    local out = {}
    for _, b in ipairs(buttons) do
        if S.Fits(b, row) then out[#out + 1] = b end
    end
    return out
end

local function WindowFor(id, role)
    local best
    for _, byRole in pairs(CastAheadBossWindows or {}) do
        local w = byRole[role]
        if w and w.spell == id and (not best or w.main - w.first > best.main - best.first) then best = w end
    end
    return best
end

function S.ViewRows(instanceID)
    local out = {}
    local spells = CastAheadDefensives and CastAheadDefensives.spells
    local role, spec = S.ViewRole(), S.ViewSpecID()
    if not (spells and role) then return out end
    local cast, wins, buttons = {}, {}
    for _, c in ipairs(CastAheadData and CastAheadData[instanceID] or {}) do
        local _, id = M.SaveRow(c.spell)
        if id then
            cast[id] = cast[id] or c
            wins[id] = wins[id] or Wins(c)
        end
    end
    for id, row in pairs(spells) do
        local key = M.SaveKey(row, role, CastAheadPriority and CastAheadPriority[id])
        if key and (row.dungeon == instanceID or cast[id]) then
            buttons = buttons or ViewButtons(spec)
            out[#out + 1] = {
                id = id, name = row.name or "", boss = row.boss or "", lead = row.lead,
                mob = row.mob == "Environment" and "ground effect" or row.mob,
                trigger = { cast = cast[id] ~= nil, bar = row.bar == true, debuff = row.aura == true },
                first = (cast[id] or BossCadence(id)).first, cd = (cast[id] or BossCadence(id)).cd,
                repeating = cast[id] ~= nil,
                wins = wins[id] or Wins({ prio = CastAheadPriority and CastAheadPriority[id] }),
                buttons = FitsRow(buttons, row),
                ep = row.ep and row.ep[role],
                say = M.ADVICE[key].say,
                window = WindowFor(id, role),
            }
        end
    end
    table.sort(out, ViewOrder)
    return out
end

local function SpellName(id)
    local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
    return name or ("spell " .. id)
end

local function ButtonName(b)
    local name = b.kind == "item" and b.id and C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(b.id)
    return name or SpellName(b.kind == "item" and b.use or b.id)
end

local function Heard(t)
    local how = {}
    if t.cast then how[#how + 1] = "cast" end
    if t.bar then how[#how + 1] = "boss timer" end
    if t.debuff then how[#how + 1] = "debuff on you" end
    return #how > 0 and table.concat(how, ", ") or "not heard"
end

local function Seconds(s) return string.format("%ds", math.floor(s + 0.5)) end

local function Cadence(r)
    local parts = {}
    if r.first then parts[#parts + 1] = "about " .. Seconds(r.first) .. " after the pull" end
    local cd = r.cd or {}
    if #cd == 1 then
        parts[#parts + 1] = (r.first and "then every " or "about every ") .. Seconds(cd[1])
    elseif #cd > 1 then
        local steps, i = {}, 1
        while i <= #cd do
            local word, n = Seconds(cd[i]), 1
            while cd[i + n] and Seconds(cd[i + n]) == word do n = n + 1 end
            steps[#steps + 1] = n > 1 and (word .. " x" .. n) or word
            i = i + n
        end
        parts[#parts + 1] = (r.first and "then " or "with gaps of about ") .. table.concat(steps, ", ") .. (r.repeating and ", repeating" or "")
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

local function WindowText(r)
    local w = r.window
    if not w then return "" end
    local stop = w.stop or w.main
    local span = stop - w.first
    local text = span >= 1 and string.format(". %d s of damage, %s is the main hit", math.floor(span + 0.5), r.name) or ""
    local best, cover
    for _, b in ipairs(r.buttons) do
        local d = Duration(b)
        if d and d >= span + S.REACTION then
            best, cover = b, w.last > stop + S.REACTION and "it through the main hit" or "all of it"
            break
        end
        if d and not best then best = b end
    end
    if not best then return text end
    local d = Duration(best)
    local floor = stop > w.first and w.first - (S.REACTION + S.MARGIN) or w.main - (r.lead or 3)
    local before = w.main - math.min(math.max(stop - (d - S.REACTION), floor), w.main - (r.lead or 3))
    return text .. string.format("%s the call comes %.1f s before it; %s (%d s) covers %s", text ~= "" and ";" or ".",
        before, ButtonName(best), math.floor(d + 0.5), cover or "the main hit")
end

local function Upper(text) return text:sub(1, 1):upper() .. text:sub(2) end

-- What changes the reading of a hit, for the line under it; nil when nothing does.
local function HitNote(r)
    local notes = {}
    local t = r.trigger
    if not (t.cast or t.bar or t.debuff) then notes[#notes + 1] = "No call: CastAhead has no way to notice this hit" end
    local wins = r.wins and M.ADVICE[r.wins]
    if wins then notes[#notes + 1] = Upper(wins.say) .. " comes first" end
    local window = WindowText(r):gsub("^%p?%s*", "")
    if window ~= "" then notes[#notes + 1] = Upper(window) end
    for _, extra in ipairs(r.notes or {}) do notes[#notes + 1] = extra end
    return #notes > 0 and table.concat(notes, ". ") or nil
end

S.EP_NOTE = "Health is the share of your health one whole hit takes (its DoT, pulses and stacks included), "
    .. "typical for your role, at +20, the level calls are judged at."
S.RAID_EP_NOTE = "Health is the share of your health taken in the worst 8 seconds while the debuff is on you, in top-player fights."
S.RAID_CAVEAT = "Debuff calls and burst phases come from top-player logs and may not match your group."
S.BURST_CAVEAT = "Burst phases come from top-player logs and may not match your group."

local NOTHING = "Nothing calls a defensive for your role."
local NO_ROLE = "No specialization role - pick a spec to see your defensives."

local function HitItem(r, when, off)
    return { kind = "hit", id = r.id, name = r.name, mob = r.mob ~= r.boss and r.mob or nil, say = r.say, buttons = r.buttons,
             when = when, ep = r.ep, note = HitNote(r), heard = Heard(r.trigger),
             lead = r.trigger.bar and not r.window and r.lead or nil, off = off }
end

-- The guide pages are lists of items: "head" a boss or Trash, "hit" one hit with its call, "skip" a debuff that was
-- checked and gets no call, "burst" the burst heading, "text" a plain line. `off` greys an item while its calls are off.
local function BossBlock(items, name, defensive, burst, off, empty)
    items[#items + 1] = { kind = "head", text = "Boss: " .. name }
    if not (defensive[1] and defensive[1].kind == "hit") then items[#items + 1] = { kind = "text", text = empty, off = off } end
    for _, item in ipairs(defensive) do items[#items + 1] = item end
    if burst then
        items[#items + 1] = { kind = "burst", text = "Burst" }
        for _, line in ipairs(burst) do items[#items + 1] = { kind = "text", text = (line:gsub("^%s+", "")) } end
    end
end

local function DungeonName(instanceID)
    local data = CastAheadData and CastAheadData[instanceID]
    return data and data.name
end

function S.Guide(instanceID)
    local off, burstOn = not CastAheadConfig.DungeonSaves(), CastAheadConfig.BurstCalls()
    local groups, order, trash = {}, {}, {}
    local function Group(name)
        if not groups[name] then groups[name], order[#order + 1] = {}, name end
        return groups[name]
    end
    for _, r in ipairs(S.ViewRows(instanceID)) do
        table.insert(r.boss ~= "" and Group(r.boss) or trash, HitItem(r, Cadence(r), off))
    end
    -- The key burst table lists every boss of the dungeon, windows or not.
    local bursts = {}
    for _, b in ipairs(CastAheadBurst and CastAheadBurst.Bosses and CastAheadBurst.Bosses(8, DungeonName(instanceID)) or {}) do
        Group(b.name)
        if burstOn then bursts[b.name] = CastAheadBurst.BossLines(b.list) end
    end
    table.sort(order)
    local items, empty = {}, S.ViewRole() and NOTHING or NO_ROLE
    for _, name in ipairs(order) do BossBlock(items, name, groups[name], bursts[name], off, empty) end
    if #trash > 0 then
        items[#items + 1] = { kind = "head", text = "Trash" }
        for _, item in ipairs(trash) do items[#items + 1] = item end
    end
    if #items == 0 then items[1] = { kind = "text", text = empty, off = off } end
    return items
end

local SKIP = {
    survivable = function(e) return string.format("takes about %d%% of your health, usually survivable", e.ep or 0) end,
    dies = function() return "the players who get it die anyway" end,
    rarely = function() return "top players rarely use a defensive for it" end,
    late = function(e) return string.format("the deadly part comes %d s after it lands, too late for a call", e.at or 0) end,
    few = function() return "too few logged cases to judge" end,
}

-- The debuffs of one raid boss on a difficulty: the role's calls, then what was checked and is not called.
local function RaidHits(entries, difficultyID, role, off)
    -- Which dispels a spec knows is only known for the one being played.
    local spec = S.ViewSpecID()
    local own = spec == S.SpecID()
    local calls, skips, buttons = {}, {}, nil
    for _, item in ipairs(entries) do
        local id, entry = item.id, item.entry
        local row, name = entry[difficultyID], entry.name or SpellName(id)
        if row and row[role] then
            buttons = buttons or ViewButtons(spec)
            local save = M.ADVICE[M.SaveKey({ [role] = true, raid = true }, role)]
            local advice = own and M.AuraAdvice({ [role] = true, dispel = entry.dispel, raid = true }) or save
            local first = not M.IsSave(advice)
            local delay = first and 0 or row.delay or 0
            local notes = {}
            if not own and role == "HEALER" and entry.dispel then
                notes[1] = string.format("Dispel %s instead if your spec removes it", entry.dispel:lower())
            end
            if row.heroic then notes[#notes + 1] = "Judged on Heroic: top players rarely get it on this difficulty" end
            calls[#calls + 1] = HitItem({ id = id, name = name, boss = entry.boss, say = save.say, buttons = FitsRow(buttons, row),
                ep = row.ep and row.ep[role], trigger = { debuff = true }, wins = first and advice.key or nil, notes = notes },
                delay > 0 and string.format("about %d s after it lands", delay) or "as it lands", off)
        else
            local skip = entry.skip and entry.skip[difficultyID]
            local e = skip and skip[role == "TANK" and "tank" or "other"]
            if e and SKIP[e.reason] then
                skips[#skips + 1] = { kind = "skip", id = id, name = name, text = "No call - " .. SKIP[e.reason](e), off = off }
            end
        end
    end
    local function ByName(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end
    table.sort(calls, ByName)
    table.sort(skips, ByName)
    for _, item in ipairs(skips) do calls[#calls + 1] = item end
    return calls
end

function S.RaidGuide(difficultyID, season)
    local function Listed(encounterID) return not season or season.raids[encounterID] end
    local off, burst = not CastAheadConfig.RaidSaves(), CastAheadConfig.BurstCalls()
    local role = S.ViewRole()
    local bosses = {}
    -- One heading per boss whatever is shown: the defensive table's name when it has the boss.
    local names = {}
    for _, entry in pairs(CastAheadRaidDefensives or {}) do
        if entry.encounter and entry.boss then names[entry.encounter] = entry.boss end
    end
    local function Boss(encounterID, name)
        local b = bosses[encounterID] or { name = names[encounterID] or name, entries = {} }
        bosses[encounterID] = b
        return b
    end
    -- The burst table lists every boss of the difficulty, windows or not.
    for _, b in ipairs(CastAheadBurst and CastAheadBurst.Bosses and CastAheadBurst.Bosses(difficultyID) or {}) do
        if Listed(b.encounter) then
            local boss = Boss(b.encounter, b.name)
            if burst then boss.burst = CastAheadBurst.BossLines(b.list) end
        end
    end
    for id, entry in pairs(CastAheadRaidDefensives or {}) do
        if Listed(entry.encounter) and (entry[difficultyID] or (entry.skip and entry.skip[difficultyID])) then
            local b = Boss(entry.encounter, entry.boss)
            b.entries[#b.entries + 1] = { id = id, entry = entry }
        end
    end
    local list = {}
    for _, b in pairs(bosses) do list[#list + 1] = b end
    table.sort(list, function(a, b) return a.name < b.name end)
    local normal = difficultyID == 14
    local empty = normal and "No defensive data for Normal." or role and NOTHING or NO_ROLE
    local items = {}
    for _, b in ipairs(list) do
        BossBlock(items, b.name, not normal and role and RaidHits(b.entries, difficultyID, role, off) or {},
            burst and (b.burst or CastAheadBurst.BossLines({})), off, empty)
    end
    if #items == 0 then items[1] = { kind = "text", text = empty, off = off } end
    return items
end

local SOUND_ROOT = "Interface\\AddOns\\CastAhead\\Sounds\\en\\"
local auraIDs = {}
local auraPending = false

local function ClearAuraSounds()
    for i = #auraIDs, 1, -1 do
        pcall(C_UnitAuras.RemoveAuraSound, auraIDs[i])
        auraIDs[i] = nil
    end
end

local function Blocked()
    return (InCombatLockdown and InCombatLockdown())
        or (C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown())
end

-- The file the game plays when a debuff lands; nil for silence. A pick has no silence at its start to wait
-- out `delay`, so a delayed call keeps our clip while there is a voice.
local function AuraFile(advice, delay)
    local kind, media = CastAheadConfig.CallSound(advice)
    if kind == "off" then return nil end
    local spoken = CastAheadConfig.PlayMode() ~= "beep"
    if type(media) == "string" and (delay == 0 or not spoken) then return media end
    return spoken and SOUND_ROOT .. advice.file .. (delay > 0 and "_d" .. delay or "") .. ".ogg" or nil
end

-- In a raid only the current difficulty's raid debuffs, elsewhere the dungeon aura rows.
-- A raid row's delay is silence at the start of its clip: the aura sound plays when the
-- debuff lands, and that is the only moment the game lets an addon hook a private aura.
local function AuraRows()
    local _, kind, difficulty = GetInstanceInfo()
    local rows = {}
    if kind == "raid" then
        for spellID, entry in pairs(CastAheadRaidDefensives or {}) do
            local row = entry[difficulty]
            if row then
                rows[spellID] = { TANK = row.TANK, DAMAGER = row.DAMAGER, HEALER = row.HEALER,
                                  delay = row.delay, dispel = entry.dispel, raid = true }
            end
        end
    else
        for spellID, row in pairs(CastAheadDefensives and CastAheadDefensives.spells or {}) do
            if row.aura then rows[spellID] = row end
        end
    end
    return rows
end

local function RegisterAuraSounds()
    if not (C_UnitAuras and C_UnitAuras.AddAuraSound and Enum and Enum.UnitAuraSoundTrigger) then return end
    if Blocked() then auraPending = true return end
    auraPending = false
    ClearAuraSounds()
    if not (CastAheadConfig.SaveCalls() and CastAheadConfig.Enabled("sound")) then return end
    for spellID, row in pairs(AuraRows()) do
        local advice = M.AuraAdvice(row, CastAheadPriority and CastAheadPriority[spellID])
        -- The delay times a defensive; a dispel is best right away.
        local delay = advice and M.IsSave(advice) and row.delay or 0
        local file = advice and AuraFile(advice, delay)
        if file then
            local ok, id = pcall(C_UnitAuras.AddAuraSound, Enum.UnitAuraSoundTrigger.Added, {
                unitToken = "player", spellID = spellID, soundFileName = file, outputChannel = CastAheadConfig.SoundChannel() })
            if ok and id then auraIDs[#auraIDs + 1] = id end
        end
    end
end

function S.AuraSoundCount() return #auraIDs end
function S.AuraPending() return auraPending end

function S.Refresh()
    wipe(memo)
    RegisterAuraSounds()
end

local function Retime(c)
    local w = c.win
    local row = M.SaveRow(c.spell)
    local save = S.PickSave({ row }, w.stop - w.first)
    c.pick = save and save.id or nil
    local floor = w.stop > w.first and w.first - (S.REACTION + S.MARGIN) or w.main - w.lead
    c.fireAt = save and save.duration
        and math.min(math.max(w.stop - (save.duration - S.REACTION), floor), w.main - w.lead) or w.main - w.lead
end

function S.Schedule(key, spellID, fireAt, endAt, advice, win)
    local c = { spell = spellID, fireAt = fireAt, endAt = endAt, advice = advice, win = win,
                candidates = spellID and { { spell = spellID, span = win and win.stop - win.first } } or nil }
    scheduled[key] = c
    if win then Retime(c) end
end

function S.Window(key)
    local c = scheduled[key]
    return c and c.win and c or nil
end

local function Missed(key, c, why)
    if c and not c.fired and not key:find("^demo:") and CastAheadRecorder then
        local now = GetTime()
        CastAheadRecorder.Note("SAVEMISS", "-", key, c.spell, string.format("%.1f", c.fireAt - now),
            string.format("%.1f", c.endAt - now), c.pausedAt and "paused" or why)
    end
end

function S.Cancel(key)
    Missed(key, scheduled[key], "cancelled")
    scheduled[key] = nil
end

function S.Peek(key)
    local c = scheduled[key]
    if c then return c.fireAt, c.endAt, c.pick end
end

local function Journal(kind, ...)
    if CastAheadRecorder then CastAheadRecorder.Note(kind, "-", ...) end
end

function S.EndAt(key)
    local c = scheduled[key]
    return c and not c.pausedAt and c.endAt or nil
end

function S.LastFiredAt() return lastFiredAt end
function S.LastCalledAt() return lastCalledAt end

local function Audible(c)
    return not CastAheadConfig.AllMuted(c.candidates) and CastAheadConfig.CallSound(c.advice, c.candidates) ~= "off"
end

function S.NextFireAt(now)
    local soonest
    for _, c in pairs(scheduled) do
        if not c.pausedAt and not c.fired and c.fireAt >= now and (not soonest or c.fireAt < soonest) and Audible(c) then
            soonest = c.fireAt
        end
    end
    return soonest
end

function S.NextWarnAt(now)
    local lead = CastAheadConfig.SaveLead()
    if lead <= 0 then return nil end
    local warnAt, fireAt
    for _, c in pairs(scheduled) do
        if not c.pausedAt and not c.fired and not c.warned and c.fireAt - lead >= now
                and (not warnAt or c.fireAt - lead < warnAt) and Audible(c) then
            warnAt, fireAt = c.fireAt - lead, c.fireAt
        end
    end
    return warnAt, fireAt
end

function S.CancelPrefix(prefix)
    for key in pairs(scheduled) do
        if key:sub(1, #prefix) == prefix then
            Missed(key, scheduled[key], "cancelled")
            scheduled[key] = nil
        end
    end
end

function S.Pause(key, now)
    local c = scheduled[key]
    if c and not c.pausedAt then c.pausedAt = now end
end

function S.Resume(key, now)
    local c = scheduled[key]
    if c and c.pausedAt then
        local held = now - c.pausedAt
        c.fireAt, c.endAt, c.pausedAt = c.fireAt + held, c.endAt + held, nil
        if c.win then c.win.first, c.win.main, c.win.stop = c.win.first + held, c.win.main + held, c.win.stop + held end
    end
end

function S.Move(key, remaining, lead, now)
    local c = scheduled[key]
    if not c then return false end
    local endAt = (c.pausedAt or now) + remaining
    if c.win then
        local shift = endAt - c.endAt
        c.win.first, c.win.main, c.win.stop, c.endAt = c.win.first + shift, endAt, c.win.stop + shift, endAt
        if c.fired then c.fireAt = c.fireAt + shift else Retime(c) end
    else
        c.endAt, c.fireAt = endAt, endAt - lead
    end
    if c.fired and c.fireAt > now and c.fireAt - (c.firedAt or now) >= lead then c.fired = nil end
    local warnAt = c.fireAt - CastAheadConfig.SaveLead()
    if c.warned and warnAt > now and warnAt - (c.warnedAt or now) >= lead then c.warned = nil end
    return true
end

local pending = {}
function S.Pending(now)
    wipe(pending)
    for _, c in pairs(scheduled) do
        if not c.pausedAt and c.fired and c.endAt > now then
            pending[#pending + 1] = { endAt = c.endAt, advice = c.advice, row = { spell = c.spell }, icons = S.Icons(c.advice, c.candidates) }
        end
    end
    return pending
end

function S.Tick(now)
    for key, c in pairs(scheduled) do
        if not c.pausedAt then
            if c.win and not c.fired then Retime(c) end
            local saveLead = CastAheadConfig.SaveLead()
            if saveLead > 0 and not c.fired and not c.warned and now >= c.fireAt - saveLead and now < c.fireAt
                    and c.fireAt - now >= math.min(WARN_CLEAR, saveLead - 0.5) then
                c.warned, c.warnedAt = true, now
                Journal("SAVESOON", key, c.spell, c.pick or "-")
                if Audible(c) then lastFiredAt = now end
                if CastAheadCore and CastAheadCore.Announce then CastAheadCore.Announce(c.advice, true, c.candidates) end
            end
            if not c.fired and now >= c.fireAt and now < c.endAt then
                c.fired, c.firedAt = true, now
                Journal("SAVE", key, c.spell, c.pick or "-")
                if Audible(c) then lastFiredAt, lastCalledAt = now, now end
                if CastAheadCore and CastAheadCore.Announce then CastAheadCore.Announce(c.advice, nil, c.candidates) end
            end
            if now >= c.endAt then
                Missed(key, c, "late")
                scheduled[key] = nil
            end
        end
    end
end
