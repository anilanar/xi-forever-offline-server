-- Monster ids on the camp puller's list (Anil, coordinator issue 506). The real squad.lua (its camp pick, its "!squad camp want"
-- command, its panel answer) and squad_camp_ids.lua run with stand-ins for the engine. No server, no database; nothing is written.
--   luajit test_squad_camp_ids.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                  <server>/scripts/enum/job_ability.codegen.lua <server>/sql        (from the server folder)
local here = (arg[0]:match('^(.*)[/\\][^/\\]*$') or '.')
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut)
    :gsub("for _, m in ipairs%({ 'squad_starter_gear',", "for _, m in ipairs({ 'squad_camp_ids', 'squad_camp_prio', 'squad_regime_mobs', 'squad_starter_gear',", 1)
    :gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)

local body = [==[
local camps, campPick = H.camps, H.campPick
local I = require('modules/custom/lua/squad_camp_ids')
SQUAD_LINK.on = false -- (links have their own tests; one check below puts them on)
local ZONE = 116
local BASE = 0x01000000 + ZONE * 4096

-- a monster with a real id, x yalms east of the camp
local function monster(index, name, x, more)
    local m = { id = BASE + index, name = name, x = x, y = 0, up = true, nm = false, level = 70, fights = false }
    for k, v in pairs(more or {}) do m[k] = v end
    function m:getID() return self.id end
    function m:getTargID() return self.id % 4096 end
    function m:getName() return self.name end
    function m:isAlive() return self.up end
    function m:isEngaged() return self.fights end
    function m:isNM() return self.nm end
    function m:getAllegiance() return 0 end
    function m:getMainLvl() return self.level end
    function m:getPos() return { x = self.x, y = self.y, z = 0 } end
    return setmetatable(m, { __index = function() return function() return 0 end end })
end

local function world(mobs, vars)
    local p = reset({})
    for k, v in pairs(vars or {}) do p.vars[k] = v end
    p.zone = ZONE
    local zone = {}
    function zone:getMobs() return mobs end
    function zone:getPlayers() return { p } end
    function p:getPartyWithTrusts() return { self } end
    function p:getPos() return { x = 0, y = 0, z = 0 } end
    function p:getZone() return zone end
    function p:getZoneID() return self.zone end
    camps[p:getID()] = { zone = ZONE, x = 0, y = 0, z = 0, puller = 8, state = 'idle', pulls = 0, nextPull = 0 }
    return p, camps[p:getID()]
end

-- three hares, two sheep, a notorious hare; the hare 126 is the far one
local function hares(vars)
    local m = {
        near  = monster(0x125, 'Forest_Hare', 5),
        hare  = monster(0x126, 'Forest_Hare', 30),
        third = monster(0x127, 'Forest_Hare', 40),
        sheep = monster(0x0D3, 'Wild_Sheep', 20),
        far   = monster(0x0D4, 'Wild_Sheep', 25),
        jack  = monster(0x128, 'Jaggedy-Eared_Jack', 10, { nm = true }),
    }
    local p, c = world({ m.near, m.hare, m.third, m.sheep, m.far, m.jack }, vars)
    return p, c, m
end
local function pickName(p, c) local m = campPick(p, c) return m and string.format('%03X', m:getID() % 4096) or 'nothing' end
local function lines(out) for l in out:gmatch('[^\n]+') do check(#l <= 150, 'at most 150 bytes: ' .. l) end end

section('one id among several of the same name')
do
    local p, c, m = hares()
    check(pickName(p, c) == '125', 'no list: the nearest, never the NM')
    local out = run(p, 'camp', 'want', '#126')
    lines(out)
    check(c.want == '#126' and has(out, 'Your puller goes for Forest Hare #126 now'), 'want #126: ' .. out)
    check(has(out, 'id ' .. (BASE + 0x126) .. ', level 70, up now'), 'and says which monster it is: ' .. out)
    check(pickName(p, c) == '126', 'the far hare 126 is picked, not the near one')
    m.hare.up = false
    check(pickName(p, c) == 'nothing', '126 is down: nothing is pulled')
    check(SQUAD_CAMPX.pick(p, c, os.time()) == nil and c.nextPull > os.time(), 'the camp waits and asks again')
    m.hare.up = true
    check(pickName(p, c) == '126', 'back up: picked again')
    m.hare.fights = true
    check(pickName(p, c) == 'nothing', 'somebody fights it: left alone')
end

section('how an id may be written')
do
    local forms = { '#126', '126', '0x126', '#0126', tostring(BASE + 0x126), '#' .. (BASE + 0x126) }
    for _, form in ipairs(forms) do
        local p, c = hares()
        run(p, 'camp', 'want', form)
        check(c.want == '#126', form .. ' is #126: ' .. tostring(c.want))
    end
    for _, form in ipairs({ '0D3', '0d3', '#D3', '#0d3', '0xd3' }) do
        local p, c = hares()
        run(p, 'camp', 'want', form)
        check(c.want == '#0D3', form .. ' is #0D3: ' .. tostring(c.want))
    end
    check(I.parse('Bee', ZONE) == nil and select(2, I.parse('Bee', ZONE)) == nil, 'Bee is a name, not hex')
    check(I.parse('1st_Gold_Musketeer', ZONE) == nil and select(2, I.parse('1st_Gold_Musketeer', ZONE)) == nil, 'a name with a digit in front')
end

section('several ids, ids with names')
do
    local p, c, m = hares()
    local out = run(p, 'camp', 'want', '#126,#127', '0D4')
    lines(out)
    check(c.want == '#126,#127,#0D4' and has(out, 'Forest Hare #126, Forest Hare #127, Wild Sheep #0D4'), 'three in one line: ' .. out)
    check(pickName(p, c) == '0D4', 'the nearest of the three')
    m.far.up = false
    check(pickName(p, c) == '126', 'then the next')
    m.hare.up, m.third.up = false, false
    check(pickName(p, c) == 'nothing', 'all three down: the puller waits, other hares and sheep are left alone')

    p, c, m = hares()
    run(p, 'camp', 'want', 'add', 'Wild_Sheep', '#126')
    check(c.want == 'Wild_Sheep,#126' and pickName(p, c) == '0D3', 'a name and an id: the nearest sheep')
    m.sheep.up, m.far.up = false, false
    check(pickName(p, c) == '126', 'no sheep up: hare 126, not the nearer hare')
    p, c = hares()
    run(p, 'camp', 'want', 'Forest', 'Hare')
    check(c.want == 'Forest_Hare', 'a name of two words, typed with a space: ' .. tostring(c.want))
    run(p, 'camp', 'want', 'Forest', 'Hare')
    check(c.want == nil, 'one name still toggles')
    run(p, 'camp', 'want', 'add', 'Forest', 'Hare', 'Wild_Sheep')
    run(p, 'camp', 'want', 'any')
    run(p, 'camp', 'want', 'Forest', 'Hare,', 'Wild', 'Sheep,', '#128')
    check(c.want == 'Forest_Hare,Wild_Sheep,#128', 'with commas: ' .. tostring(c.want))
end

section('sent twice, add and remove, names toggle as before')
do
    local p, c = hares()
    for _ = 1, 2 do run(p, 'camp', 'want', 'add', '#126,#127') end
    check(c.want == '#126,#127', 'add twice: both stay: ' .. tostring(c.want))
    for _ = 1, 2 do run(p, 'camp', 'want', '#126,#127') end
    check(c.want == '#126,#127', 'without add, twice: both stay')
    for _ = 1, 2 do run(p, 'camp', 'want', '#0D3') end
    check(c.want == '#126,#127,#0D3', 'one id twice: it stays')
    run(p, 'camp', 'want', 'Wild_Sheep')
    check(c.want == '#126,#127,#0D3,Wild_Sheep', 'a name is added beside them')
    run(p, 'camp', 'want', 'wild_sheep')
    check(c.want == '#126,#127,#0D3', 'and a second click takes the name off')
    run(p, 'camp', 'want', 'add', 'Wild_Sheep')
    run(p, 'camp', 'want', 'add', 'Wild_Sheep')
    check(c.want == '#126,#127,#0D3,Wild_Sheep', 'add with a name never takes it off')
    run(p, 'camp', 'want', 'remove', '#127')
    check(c.want == '#126,#0D3,Wild_Sheep', 'remove one id')
    local out = run(p, 'camp', 'want', 'remove', '#127')
    check(c.want == '#126,#0D3,Wild_Sheep' and has(out, 'Not on the list: #127. The list stays as it was.'), 'remove it again: ' .. out)
    run(p, 'camp', 'want', '-#0D3')
    run(p, 'camp', 'want', '+#125')
    check(c.want == '#126,Wild_Sheep,#125', 'the + and - marks work with ids: ' .. tostring(c.want))
    run(p, 'camp', 'want', 'remove', 'ids')
    check(c.want == 'Wild_Sheep', 'remove ids: the name stays: ' .. tostring(c.want))
    out = run(p, 'camp', 'want', 'remove', 'ids')
    check(c.want == 'Wild_Sheep' and has(out, 'There is no id on the list'), 'remove ids with none on the list: ' .. out)
    out = run(p, 'camp', 'want', 'remove', 'Wild_Sheep')
    check(c.want == nil and has(out, 'back to anything'), 'the last one off: anything again: ' .. out)
    run(p, 'camp', 'want', 'add', '#126')
    run(p, 'camp', 'want', 'any')
    check(c.want == nil, 'any clears the ids too')
    out = run(p, 'camp', 'want', 'add')
    check(c.want == nil and has(out, 'Use !squad camp want add'), 'add with nothing: ' .. out)
end

section('an NM: only by its exact id')
do
    local p, c, m = hares()
    run(p, 'camp', 'want', 'Jaggedy-Eared_Jack')
    check(pickName(p, c) == 'nothing', 'by name: never pulled, as before')
    run(p, 'camp', 'want', 'any')
    local out = run(p, 'camp', 'want', '#128', '#126')
    check(has(out, 'a notorious monster') and pickName(p, c) == '128', 'by id: pulled: ' .. out)
    m.jack.up = false
    check(pickName(p, c) == '126', 'its placeholder while it is down')
end

section('ids that cannot be used')
do
    local p, c = hares()
    run(p, 'camp', 'want', '#126')
    local other = tostring(0x01000000 + 103 * 4096 + 0x126)
    local out = run(p, 'camp', 'want', 'add', other)
    lines(out)
    check(c.want == '#126' and has(out, 'Not added: ' .. other .. ' (a monster of another area). The list stays as it was.'), 'another zone: ' .. out)
    out = run(p, 'camp', 'want', '#FFE')
    check(c.want == '#126' and has(out, 'Not added: #FFE (no such monster here)'), 'no such monster: ' .. out)
    for _, bad in ipairs({ '#1126', '#zz', '99999', '#000' }) do
        out = run(p, 'camp', 'want', bad)
        check(c.want == '#126' and has(out, 'Not added: '), bad .. ': ' .. out)
    end
    out = run(p, 'camp', 'want', '#FFE,#127')
    check(c.want == '#126,#127' and has(out, 'Not added: #FFE') and not has(out, 'stays as it was'), 'the good one of a line is added: ' .. out)
    p.zone = 103
    out = run(p, 'camp', 'want', '#125')
    check(c.want == '#126,#127' and has(out, 'another area'), 'the camp is in another area: ' .. out)
    out = run(p, 'camp', 'move')
    check(c.want == nil and c.zone == 103, 'a camp moved to another area drops the ids')
    p, c = hares()
    camps[p:getID()] = nil
    out = run(p, 'camp', 'want', '#126')
    check(has(out, 'Set a camp first'), 'no camp: ' .. out)
end

section('level limit, range, floor, leash, links, other players, priority, page')
do
    local p, c, m = hares()
    run(p, 'camp', 'want', '#126')
    m.hare.level = 75 + 25
    check(pickName(p, c) == '126', '25 levels above you: pulled')
    m.hare.level = 75 + 26
    check(pickName(p, c) == 'nothing', '26 above: too strong, as for a name')
    m.hare.level = 70
    m.hare.x = 61
    check(pickName(p, c) == 'nothing', 'beyond the pull range (60)')
    p.vars.SQUAD_PULL_RANGE = 100
    check(pickName(p, c) == '126', 'a longer range set: pulled')
    m.hare.y = 15
    check(pickName(p, c) == 'nothing', 'on another floor')
    m.hare.y = 0
    c.skip = { [m.hare.id] = os.time() + 100 }
    check(pickName(p, c) == 'nothing', 'given up a moment ago (leash): left alone for its two minutes')
    c.skip = nil
    SQUAD_LINK.on = true
    m.near.x = 99
    check(pickName(p, c) == '126', 'another hare beside it: still pulled')
    SQUAD_LINK.on = false

    p, c = hares()
    run(p, 'camp', 'want', '#0D4,#0D3')
    check(pickName(p, c) == '0D3', 'priority off: the nearest')
    p.vars.SQUAD_CAMP_PRIO = 1
    check(pickName(p, c) == '0D4', 'priority on: the first on the list wins by its 8 yalms (25 - 8 < 20)')
    local out = run(p, 'camp', 'want', 'order', '#0D3', '1')
    check(c.want == '#0D3,#0D4' and has(out, 'Pull order: Wild Sheep #0D3, Wild Sheep #0D4'), 'order takes an id: ' .. out)
    check(pickName(p, c) == '0D3', 'and the pick follows')
    check(I.ranks({ 'Wild_Sheep', '#126' })[0x126] == 2, 'an id has its own place')

    -- (page 89 = Mandragora, as in test_squad_camp_priority.lua)
    local a, b = monster(0x20, 'Mandragora', 15), monster(0x21, 'River_Crab', 8)
    p, c = world({ a, b }, { ['[regime]id'] = 89, ['[regime]needed1'] = 4, SQUAD_CAMP_PAGE = 1 })
    run(p, 'camp', 'want', '#021', '#020')
    check(pickName(p, c) == '020', 'page bonus: 15 - 10 < 8')
end

section('a new camp, the texts')
do
    local p, c, m = hares()
    run(p, 'camp', 'want', '#126')
    run(p, 'camp')
    c = camps[p:getID()]
    check(c.want == '#126' and has(run(p, 'camp', 'status'), 'Pulling only: Forest Hare #126'), 'a new camp in the area keeps the list and the names')
    m.hare.up = false
    local text
    local wait = SQUAD_CAMPX.wait
    SQUAD_CAMPX.wait = function(_, _, _, _, t) text = t end
    SQUAD_CAMPX.pick(p, c, os.time())
    SQUAD_CAMPX.wait = wait
    check(has(text, 'waiting for pops: no Forest Hare #126 up to level 100'), 'the waiting line: ' .. tostring(text))

    local many = {}
    for i = 1, 45 do many[i] = monster(0x200 + i, 'Marine_Dhalmel', i) end
    p, c = world(many)
    local words = {}
    for i = 1, 45 do words[i] = string.format('#%03X', 0x200 + i) end
    local out = run(p, 'camp', 'want', 'add', table.concat(words, ','))
    lines(out)
    local n = select(2, c.want:gsub('#', ''))
    check(n == I.MAX_IDS and has(out, 'at most 40 ids') and has(out, ' more now'), '45 ids: 40 are taken, in short lines: ' .. out)
end

section('the menu lines')
xi.recruits = {} -- (no recruits in this test)
do
    local p, c, m = hares()
    m.third.up = false
    local out = run(p, 'panel')
    check(has(out, 'squadpanel:campwant|-') and has(out, 'squadpanel:campids|1') and not has(out, 'squadpanel:campid|'), 'no list: ' .. #out .. ' bytes')
    run(p, 'camp', 'want', 'Wild_Sheep,#126,#127')
    out = run(p, 'panel')
    check(has(out, 'squadpanel:campwant|Wild_Sheep,#126,#127\n'), 'an older menu reads the same line as before')
    check(has(out, 'squadpanel:campid|126|Forest_Hare|1\n') and has(out, 'squadpanel:campid|127|Forest_Hare|0\n'), 'one line per id, up or down')
    check(has(out, 'squadpanel:campmob|Forest_Hare|') and has(out, 'squadpanel:end'), 'the kinds and the end are still there')
    local many = {}
    for i = 1, 40 do many[i] = monster(0x200 + i, 'Marine_Dhalmel', i) end
    p, c = world(many)
    local words = {}
    for i = 1, 40 do words[i] = string.format('#%03X', 0x200 + i) end
    run(p, 'camp', 'want', 'add', table.concat(words, ','))
    out = run(p, 'panel')
    local back = {}
    for l in out:gmatch('[^\n]+') do
        if has(l, 'campwant') then
            check(#l <= 150, 'a long list goes in parts: ' .. #l)
            back[#back + 1] = l:match('|(.*)$')
        end
    end
    check(#back > 1 and table.concat(back, ',') == c.want, 'the parts are the whole list')
end
]==]

local tail = '\nio.write(string.format("\\ntest_squad_camp_ids: %d passed, %d failed\\n", passed, failed))\nos.exit(failed == 0 and 0 or 1)\n'
assert(load(prefix .. body .. tail, '=test_squad_camp_ids'))()
