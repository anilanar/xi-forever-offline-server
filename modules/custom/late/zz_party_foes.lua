-----------------------------------
-- Which monsters are on your party (written for Anil, 2026-12-27, coordinator issue 520). For Squad Watch, the page on his phone:
-- the released files name a monster only while you fight yourself, so while the squad fought alone the page showed nobody.
--
-- Once a second, while there is one, log/foes_<your name>.json gets every monster that a member of your party (you, your mates,
-- their pets) fights, or that has one of them on its list of hate:
--   {"time":1798393375,"zone":145,"foes":[{"id":17371513,"name":"Yagudo_Mendicant","lvl":15,"hpp":62,"by":4,"you":0}],"beats":812,"ms":95}
--      by: how many of you fight it, you: 1 when you do. Those that most fight come first
--      beats, ms: what this file has cost since the server started: how often it looked, and the milliseconds for all of that
-- When the last one is gone it writes one empty list, and then nothing until the next one comes. The file is written over, so it
-- stays small. A reader may find it half written and then has to look again.
--
-- It asks only the members for what they fight and who hates them, never the area for its monsters. Nothing in the game changes.
-- Lives in modules/custom/late so server updates keep it. Delete this file (and restart) to remove it.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('zz_party_foes')

local PATH   = 'log/foes_%s.json' -- (relative to the server folder)
local MOST   = 24                 -- monsters in one report: enough for any link, and the file stays small
local BOT_ID = 16000000           -- the world's bots have ids from here (when the server has no BotIsBot)

local open    = {} -- [char id] = true while the last report named a monster
local beats   = 0
local spent   = 0
local errorAt = 0

local function isBot(player)
    if type(BotIsBot) == 'function' then
        return BotIsBot(player:getID())
    end

    return player:getID() >= BOT_ID
end

-- the living monsters that fight the party or that it fights: a list, and nothing twice
local function foesOf(player)
    local list, known = {}, {}
    local zone        = player:getZoneID()
    local you         = player:getID()

    local function add(mob)
        if not mob or not mob:isMob() or not mob:isAlive() or mob:getAllegiance() == player:getAllegiance() then
            return nil
        end

        local id = mob:getID()
        if not known[id] then
            known[id] = { id = id, mob = mob, by = 0, you = 0 }
            list[#list + 1] = known[id]
        end

        return known[id]
    end

    local function hated(entity)
        for _, mob in pairs(entity:getNotorietyList() or {}) do
            -- (one that gave up and walks home may still be on the list for a moment)
            if mob:isEngaged() then
                add(mob)
            end
        end
    end

    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if member:getZoneID() == zone then
            local foe = member:isEngaged() and add(member:getTarget())
            if foe then
                foe.by  = foe.by + 1
                foe.you = member:getID() == you and 1 or foe.you
            end

            hated(member)
            local pet = member:getPet()
            if pet then
                hated(pet)
            end
        end
    end

    table.sort(list, function(a, b)
        if a.by ~= b.by then
            return a.by > b.by
        end

        return a.id < b.id
    end)

    return list, zone
end

local function write(player, now, zone, list)
    local parts = {}
    for i = 1, math.min(#list, MOST) do
        local foe = list[i]
        parts[i] = string.format('{"id":%d,"name":"%s","lvl":%d,"hpp":%d,"by":%d,"you":%d}', foe.id,
            (foe.mob:getName():gsub('[%c"\\]', '')), foe.mob:getMainLvl(), foe.mob:getHPP(), foe.by, foe.you)
    end

    local out = io.open(string.format(PATH, player:getName()), 'w')
    if out then
        out:write(string.format('{"time":%d,"zone":%d,"foes":[%s],"beats":%d,"ms":%d}\n', now, zone, table.concat(parts, ','), beats,
            math.floor(spent * 1000 + 0.5)))
        out:close()
    end
end

local function beat(player, now)
    local id    = player:getID()
    local began = os.clock()
    local list, zone = foesOf(player)
    beats = beats + 1
    if #list > 0 or open[id] then
        write(player, now, zone, list)
        open[id] = #list > 0 or nil
    end

    spent = spent + os.clock() - began
end

-- (the ticks of the character and not a timer: leaving a battlefield clears the timers)
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    local ok, bot = pcall(isBot, player)
    if ok and not bot then
        local last = 0
        player:addListener('TICK', 'PARTY_FOES', function(who)
            local now = GetSystemTime()
            if now == last then
                return
            end

            last = now
            local fine, problem = pcall(beat, who, now)
            if not fine and now >= errorAt then
                errorAt = now + 60
                print(string.format('[partyfoes] ERROR %s', (tostring(problem):gsub('%%', ''))))
            end
        end)
    end

    return result
end)

return m
