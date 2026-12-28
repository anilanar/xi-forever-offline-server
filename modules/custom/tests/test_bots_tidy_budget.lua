-- The bots' bag tidying never holds up the map server (2026-12-27, krazy's FFXI-4001), run on the real code: the keep rule
-- (bots_live_keep.lua) answers as a plain count over the whole bag does, and asks once per piece and bag; the field pass
-- (bots_live_inventory.lua fieldTick) stops at its time limit and goes on with the next bot a second later.
--   luajit test_bots_tidy_budget.lua <server root>
local root = assert(arg[1], 'usage: test_bots_tidy_budget.lua <server root>')
local passed, failed = 0, 0
local function check(ok, label)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.write('FAIL: ', label, '\n')
    end
end

local function readAll(path)
    local f = assert(io.open(path, 'rb'))
    local text = f:read('*a')
    f:close()

    return (text:gsub('\r\n', '\n'))
end

-- the text from `from` up to (not including) `to`
local function cut(text, from, to)
    local a = assert(text:find(from, 1, true), 'not found: ' .. from)
    local b = assert(text:find(to, a, true), 'not found: ' .. to)

    return text:sub(a, b - 1)
end

local clock, wall = 0, 1000
local realTime, realClock = os.time, os.clock
os.time = function()
    return wall
end

os.clock = function()
    return clock
end

-----------------------------------
-- the keep rule
-----------------------------------
local keepSrc = readAll(root .. '/modules/custom/lua/bots_live_keep.lua')
local INDEX = assert(loadfile(root .. '/modules/custom/lua/bots_gear_index.lua'))()
xi = { inv = {}, item = { GIL = 65535 } }
for i, name in ipairs({ 'INVENTORY', 'MOG_SAFE', 'MOG_CASE', 'WARDROBE', 'WARDROBE_2', 'WARDROBE_3', 'WARDROBE_4', 'WARDROBE_5',
    'WARDROBE_6', 'WARDROBE_7' }) do
    xi.inv[name] = i
end

local PAIR = { [11] = true, [12] = true, [13] = true, [14] = true }
local env = [[
local INDEX, JOBS, PAIR = ...
local bit = require('bit')
local L, VALUE, OUTGROWN, DATA = {}, {}, 20, {}
]]
local keep = assert(loadstring(env
    .. cut(keepSrc, 'local JOB_ID = {}', 'L.gearIndex = INDEX')
    .. cut(keepSrc, 'local function playable(bot)', "local logged = {}")
    .. cut(keepSrc, 'function L.levelingPiece', 'xi.botsGearUsefulAny')
    .. 'return { L = L, keepFor = keepFor, entriesFor = entriesFor }', '=keep'))
local JOBS = { 'WAR', 'MNK', 'WHM', 'BLM', 'RDM', 'THF', 'PLD', 'DRK', 'BST', 'BRD', 'RNG', 'SAM', 'NIN', 'DRG', 'SMN', 'BLU', 'COR', 'PUP' }
keep = keep(INDEX, JOBS, PAIR)

GetReadOnlyItem = function(id)
    return { getReqLvl = function()
        return INDEX[id] and INDEX[id][1] or 0
    end }
end

local reads = 0
local function newBot(id, set, levels)
    return {
        getID = function() return id end,
        hasJob = function(_, job) return (levels[job] or 0) > 0 end,
        getJobLevel = function(_, job) return levels[job] or 0 end,
        getMainJob = function() return 1 end,
        getEquipID = function() return 0 end,
        getItems = function(_, container)
            reads = reads + 1
            local out = {}
            for itemId, n in pairs(container == xi.inv.INVENTORY and set or {}) do
                out[#out + 1] = { getID = function() return itemId end, getQuantity = function() return n end }
            end

            return out
        end,
    }
end

-- the rule in its plainest form: how many pieces are better, over the whole bag
local function isKept(set, job, id, fits)
    for _, mine in ipairs(keep.entriesFor(job, id)) do
        local better = 0
        for otherId, n in pairs(set) do
            for _, o in ipairs(otherId ~= id and keep.entriesFor(job, otherId) or {}) do
                if o.slot == mine.slot and fits(mine, o) and (o.score > mine.score or (o.score == mine.score and otherId < id)) then
                    better = better + n
                end
            end
        end

        if better < (PAIR[mine.slot] and 2 or 1) then
            return true
        end
    end

    return false
end

local ids = {}
for id in pairs(INDEX) do
    ids[#ids + 1] = id
end

table.sort(ids)
math.randomseed(1227)
local wrong, wrongAny, wrongAgain, asked = 0, 0, 0, 0
for n = 1, 12 do
    local set, levels = {}, {}
    for _ = 1, math.random(20, 160) do
        local id = ids[math.random(#ids)]
        set[id] = (set[id] or 0) + 1
    end

    for job = 1, 18 do
        levels[job] = math.random() < 0.4 and math.random(1, 75) or 0
    end

    local bot = newBot(n, set, levels)
    for id in pairs(set) do
        local want, any = false, false
        for job = 1, 18 do
            local lvl = levels[job]
            local function upTo(mine, o)
                return not o.dummy and o.level <= math.max(mine.level, lvl)
            end

            if lvl > 0 or job <= 6 then
                want = want or isKept(set, JOBS[job], id, upTo)
            end

            any = any or (lvl > 0 and isKept(set, JOBS[job], id, upTo)) or isKept(set, JOBS[job], id, function(mine, o)
                return math.ceil(math.max(o.level, 1) / 10) == math.ceil(math.max(mine.level, 1) / 10)
            end)
        end

        asked = asked + 1
        local job = keep.keepFor(bot, id)
        wrong = wrong + ((job ~= nil) ~= want and 1 or 0)
        wrongAny = wrongAny + (keep.L.usefulAnyJob(bot, id) ~= any and 1 or 0)
        wrongAgain = wrongAgain + ((keep.keepFor(bot, id) ~= job or keep.L.usefulAnyJob(bot, id) ~= any) and 1 or 0)
    end
end

check(asked > 500 and wrong == 0, string.format('the keep rule differs for %d of %d pieces', wrong, asked))
check(wrongAny == 0, string.format('the any-job rule differs for %d of %d pieces', wrongAny, asked))
check(wrongAgain == 0, 'the kept answer is the first answer')

-- a changed bag is seen when the bag is read again
do
    local set = { [ids[1]] = 1 }
    for _, id in ipairs(ids) do
        if keep.entriesFor('WAR', id)[1] then
            set = { [id] = 1 }
            break
        end
    end

    local id = next(set)
    local slot, best = keep.entriesFor('WAR', id)[1].slot, nil
    for _, other in ipairs(ids) do
        local e = keep.entriesFor('WAR', other)
        if #e == 1 and e[1].slot == slot and e[1].level <= 75 and not e[1].dummy and (not best or e[1].score > best.score) then
            best = { id = other, score = e[1].score }
        end
    end

    local bot = newBot(500, set, { 75 })
    bot.hasJob = function() return false end
    check(keep.keepFor(bot, id) ~= nil, 'its only piece is kept')
    set[best.id] = 2
    local before = reads
    check(keep.keepFor(bot, id) ~= nil and reads == before, 'within the same bag nothing is read again')
    wall = wall + 2
    keep.keepFor(bot, id)
    check(reads > before, 'two seconds later the bag is read again')
    local e = keep.entriesFor('WAR', id)
    if #e == 1 then
        check(keep.keepFor(bot, best.id) ~= nil, 'the better piece is kept')
    end
end

-----------------------------------
-- the field pass
-----------------------------------
local invSrc = readAll(root .. '/modules/custom/lua/bots_live_inventory.lua')
local visits, working, cost, mode = {}, {}, 0, 'on'
BotList = function()
    local out = {}
    for id = 1, 10 do
        out[id] = { online = id ~= 10 }
    end

    return out
end

BotWorkingOn = function(id)
    working[#working + 1] = id
end

local tick = assert(loadstring([[
local L, INV, fieldBot = ...
local FIELD_CHECK, lastField = 5, 0
]] .. cut(invSrc, 'local FIELD_BUDGET', '-- (2026-12-02 head-start test') .. 'return fieldTick', '=field'))(
    { mode = function() return mode end }, { learnQueue = {} }, function(id)
        visits[#visits + 1] = id
        clock = clock + cost
        if id == 3 then
            error('a bot that fails')
        end
    end)

tick()
check(#visits == 9, 'quick bots: all nine who are online in one tick, a failing one too')
tick()
check(#visits == 9, 'no new round within 5 seconds')

visits, working, cost, wall = {}, {}, 0.06, wall + 5
tick()
check(#visits == 3, 'slow bots: it stops at 0.15 seconds, got ' .. #visits)
check(working[1] == visits[1] and working[#working] == 0, 'the bot it works on is named, and nobody afterwards')
tick()
tick()
local seen = {}
for _, id in ipairs(visits) do
    seen[id] = (seen[id] or 0) + 1
end

check(#visits == 9 and seen[3] == 1 and seen[9] == 1 and seen[10] == nil, 'the rest follow in the next ticks, each once')

visits, cost, wall = {}, 5, wall + 5
tick()
check(#visits == 1, 'a very slow bot: one a tick')
mode = 'off'
tick()
mode, wall, cost = 'on', wall + 5, 0
visits = {}
tick()
check(#visits == 9, 'switched off and on again: a new round')

os.time, os.clock = realTime, realClock
print(string.format('%d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
