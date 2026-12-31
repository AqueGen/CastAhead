-- Copyright (c) 2026 AqueGen. All rights reserved. See LICENSE.
-- One data set per Mythic+ season. Calls follow the dungeon the player stands in;
-- the season only decides which dungeons the window lists.
CastAheadSeasons = {}
local S = CastAheadSeasons

local list = {}
local DUNGEON_DIFFICULTY = 8

local function Merge(into, from)
    for key, value in pairs(from or {}) do into[key] = value end
end

local function Register(id, name, data, raidDefensives, burstWindows, draft)
    local dungeons, raids = {}, {}
    for _, entry in pairs(raidDefensives or {}) do raids[entry.encounter] = true end
    for encounterID, byDifficulty in pairs(burstWindows or {}) do
        if next(byDifficulty) ~= DUNGEON_DIFFICULTY then raids[encounterID] = true end
    end
    for instanceID in pairs(data) do dungeons[instanceID] = true end
    list[#list + 1] = { id = id, name = name, label = draft and name .. " (draft)" or name, draft = draft,
        dungeons = dungeons, raids = raids }
    table.sort(list, function(a, b) return a.id < b.id end)
end

-- Folds a season's tables into the shared ones. A dungeon that comes back is
-- replaced as a whole, so the newer season's timings win and the two never mix.
function S.Add(season)
    for instanceID in pairs(season.data) do
        for _, known in ipairs(list) do known.dungeons[instanceID] = nil end
        if CastAheadExtra then CastAheadExtra[instanceID] = nil end
        if CastAheadTraits then CastAheadTraits[instanceID] = nil end
    end
    Merge(CastAheadData, season.data)
    Merge(CastAheadPriority, season.priority)
    Merge(CastAheadDefensives.spells, season.defensives.spells)
    Merge(CastAheadDefensives.alias, season.defensives.alias)
    Merge(CastAheadBossCadence, season.bossCadence)
    Merge(CastAheadBossDelays, season.bossDelays)
    Merge(CastAheadBossWindows, season.bossWindows)
    Merge(CastAheadPullWindows, season.pullWindows)
    Merge(CastAheadBurstWindows, season.burstWindows)
    Merge(CastAheadRaidDefensives, season.raidDefensives)
    Register(season.id, season.name, season.data, season.raidDefensives, season.burstWindows, season.draft)
end

function S.List()
    return list
end

function S.Get(id)
    for _, season in ipairs(list) do
        if season.id == id then return season end
    end
end

function S.Of(instanceID)
    for _, season in ipairs(list) do
        if season.dungeons[instanceID] then return season end
    end
end

function S.Dungeons(season)
    local out = {}
    for instanceID in pairs(season.dungeons) do
        local data = CastAheadData[instanceID]
        out[#out + 1] = { id = instanceID, name = data and data.name or tostring(instanceID) }
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- The season whose dungeons the game lists for Mythic+ right now; the newest
-- finished set while the game has no list yet.
function S.Current()
    local best, most = nil, 0
    if C_ChallengeMode and C_ChallengeMode.GetMapTable then
        local counts = {}
        for _, challengeID in ipairs(C_ChallengeMode.GetMapTable() or {}) do
            local season = S.Of(select(6, C_ChallengeMode.GetMapUIInfo(challengeID)) or 0)
            if season then
                counts[season] = (counts[season] or 0) + 1
                if counts[season] > most then best, most = season, counts[season] end
            end
        end
    end
    if best then return best end
    for i = #list, 1, -1 do
        if not list[i].draft then return list[i] end
    end
    return list[#list]
end

Register(2, "Season 2", CastAheadData, CastAheadRaidDefensives, CastAheadBurstWindows)
