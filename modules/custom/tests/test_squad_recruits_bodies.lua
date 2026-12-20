-- (2026-12-16) "Squadmates: New | Classic" in the launcher (main.SQUAD_BODIES). The real squad_recruits.lua with stand-ins
-- for the map server: R.bodyMode under each setting, !recruit body and !recruit conversion on | off answering where the
-- setting lives, the character's own value left as it is, the one-time notice at log in, who holds a wanted name, the
-- conversion check's lines, and Classic as before when the setting is left to each character (0 or missing).
--   luajit test_squad_recruits_bodies.lua <server root>
local SERVER = assert(arg[1], 'usage: test_squad_recruits_bodies.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end

print = function() end
local tmp = os.getenv('TEMP') or os.getenv('TMP') or '.'
local STATE = tmp .. '/test_squad_recruits_bodies_state.lua'
for _, p in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(p) end

-- the squad tables: mates[id] = { charid, slot, name, race, face, mjob, sjob }
local mates = {}
function GetSquad(charid)
    local out = {}
    for id, m in pairs(mates) do
        if m.charid == charid then
            out[#out + 1] = { id = id, slot = m.slot, name = m.name, race = m.race, face = m.face, mjob = m.mjob, sjob = m.sjob, jobs = {} }
        end
    end

    table.sort(out, function(a, b) return a.slot < b.slot end)
    return out
end
function SetSquadJob() end
function SaveSquadMate() return 1 end

local bots = {}
BotIsBot = function(id) return id >= 16000000 end
BotList = function() return bots end
BotJoinParty = function() return true end
BotLogin = function() return true end
BotLogout = function() return true end
local serverVars = {}
GetServerVariable = function(k) return serverVars[k] or 0 end
SetServerVariable = function(k, v) serverVars[k] = v end

local function newPlayer(id, name, gm)
    local vars, told, timers = {}, {}, {}
    return {
        vars = vars, told = told, timers = timers,
        getID = function() return id end,
        getName = function() return name end,
        getGMLevel = function() return gm and 5 or 0 end,
        getCharVar = function(_, k) return vars[k] or 0 end,
        setCharVar = function(_, k, v) vars[k] = (v ~= 0) and v or nil end,
        printToPlayer = function(_, text) told[#told + 1] = text end,
        getPartyWithTrusts = function() return {} end,
        timer = function(self, _ms, fn) timers[#timers + 1] = function() fn(self) end end,
    }
end

local override = {}
package.preload['modules/module_utils'] = function()
    Module = { new = function(_, name)
        return setmetatable({ name = name, addOverride = function(_, path, fn) override[path] = fn end }, { __index = function() return function() end end })
    end }
    return true
end

-- a bot friend (bots_friends.lua F.isFriendBot)
local friendBots = {}
package.preload['modules/custom/lua/bots_friends'] = function()
    return { isFriendBot = function(id) return friendBots[id] ~= nil end, friendsOf = function(id) return friendBots[id] or {} end,
        botsOf = function() return {} end }
end

xi = { recruits = { STATE_PATH = STATE }, squad = { MAX_SLOTS = 18 }, settings = { main = {} } }
dofile(SERVER .. '/modules/custom/lua/squad_recruits.lua')
local R = xi.recruits
local function setting(v) xi.settings.main.SQUAD_BODIES = v end
local function told(p) return table.concat(p.told, '\n') end

-- 1. R.bodyMode under each setting, whatever the character chose
local p = newPlayer(21, 'Owner')
setting(nil)
check((R.bodyMode(p)) == 'classic' and R.worldBodies() == nil, 'no setting (an older settings file): the character\'s own rule, Classic')
setting(0)
check((R.bodyMode(p)) == 'classic', 'SQUAD_BODIES 0: the character\'s own rule')
p.vars[R.BODY_VAR] = 2
check((R.bodyMode(p)) == 'new', '... and its own choice New counts')
p.vars[R.BODY_VAR] = 1
setting(2)
local mode, chosen, launcher = R.bodyMode(p)
check(mode == 'new' and chosen == true and launcher == true, 'SQUAD_BODIES 2: New for a character that chose Classic')
check(R.newBodies(p) == true, '... newBodies follows it')
setting(1)
p.vars[R.BODY_VAR] = 2
mode, chosen, launcher = R.bodyMode(p)
check(mode == 'classic' and launcher == true, 'SQUAD_BODIES 1: Classic for a character that chose New')
serverVars[R.CONVERT_VAR] = 1
check((R.bodyMode(p)) == 'classic', '... the world\'s old conversion switch does not decide either')
serverVars[R.CONVERT_VAR] = nil

-- 2. !recruit body answers where it is set; the character's value is left as it is
setting(2)
p.vars[R.BODY_VAR] = 1
for i = #p.told, 1, -1 do p.told[i] = nil end
check(R.setBodyMode(p, 'classic') == false and p.vars[R.BODY_VAR] == 1, '!recruit body classic: refused, the stored Classic stays')
check(has(told(p), 'New (characters of their own)') and has(told(p), 'Rules > Squad > Squadmates'), 'it says New, and where: ' .. told(p))
check(R.setBodyMode(p, '') == false and p.vars[R.BODY_VAR] == 1, '!recruit body alone: the same answer, nothing changed')
setting(0)
local p0 = newPlayer(25, 'Legacy')
check(R.setBodyMode(p0, 'new') == true and p0.vars[R.BODY_VAR] == 2, 'SQUAD_BODIES 0: !recruit body works as before')

-- 3. !recruit conversion on | off
setting(2)
local gm = newPlayer(26, 'Gm', true)
R.command(gm, 'conversion', 'on')
check(serverVars[R.CONVERT_VAR] == nil and has(told(gm), 'set in the launcher'), 'the launcher decides: conversion on changes nothing and says where: ' .. told(gm))
setting(0)
R.command(gm, 'conversion', 'on')
check(serverVars[R.CONVERT_VAR] == 1, 'left to each character: the GM switch works as before')
serverVars[R.CONVERT_VAR] = nil

-- 4. who holds a name, and what the check says
local st = R.loadState()
bots[16000001] = { name = 'Ayame' }    -- a bot player of the world
bots[16000002] = { name = 'Kupipi' }   -- a bot friend
bots[16000003] = { name = 'Lion' }     -- someone's recruit
bots[16000004] = { name = 'Zeid' }     -- another player's squad mate's character
friendBots[16000002] = { 'Player' }
st[16000003] = { owner = 30, at = 1, out = 0, name = 'Lion', ws = {}, mate = 0, built = 1, off = 0, snap = '' }
st[16000004] = { owner = 30, at = 1, out = 0, name = 'Zeid', ws = {}, mate = 77, built = 1, off = 0, snap = '' }
R.saveState()
check(R.nameHolder('Ayame', bots, st) == 'bot', 'a bot player of the world')
check(R.nameHolder('kupipi', bots, st) == 'friend', 'a bot friend (case does not matter)')
check(R.nameHolder('Lion', bots, st) == 'recruit', 'a recruited bot player')
check(R.nameHolder('Zeid', bots, st) == 'squadmate', 'another player\'s squad mate')
check(R.nameHolder('Nanaa', bots, st) == nil, 'a free name')
check(R.nameHolder('Zeid', bots, st, 30) == 'yours', 'seen by its owner: another character of its own squad')

local q = newPlayer(22, 'Player')
mates[1] = { charid = 22, slot = 1, name = 'Ayame', race = 2, face = 1, mjob = 3, sjob = 0 }
mates[2] = { charid = 22, slot = 2, name = 'Kupipi', race = 7, face = 0, mjob = 3, sjob = 0 }
mates[3] = { charid = 22, slot = 3, name = 'Lion', race = 2, face = 1, mjob = 6, sjob = 0 }
mates[4] = { charid = 22, slot = 4, name = 'Zeid', race = 8, face = 1, mjob = 8, sjob = 0 }
mates[5] = { charid = 22, slot = 5, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
setting(2)
local n, clashes = R.conversionCheck(q)
check(n == 5 and #clashes == 4, 'five squad mates, four names held: ' .. tostring(n) .. ' ' .. tostring(#clashes))
local text = told(q)
-- (a bot player of the world gives way only where the map server can rename: test_squad_recruits_giveway.lua)
check(has(text, 'Ayame: gets its character the first time you call it (the name Ayame is held by a bot player of this world (this map server cannot rename a character): its character will be called Ayamea, the card keeps Ayame)'),
    'Ayame: the holder and the name it gets: ' .. text)
check(has(text, 'held by your bot friend (this map server cannot rename a character): its character will be called Kupipia'), 'Kupipi: your bot friend, on a server that cannot rename')
check(has(text, 'held by a recruited bot player: its character will be called Liona'), 'Lion: a recruit')
check(has(text, 'held by another player\'s squad mate: its character will be called Zeida'), 'Zeid: another squad mate')
check(has(text, 'Nanaa: gets its character the first time you call it.'), 'Nanaa: no clash')
check(has(text, '5 squad mates. Your squad comes as New (characters of their own) (set in the launcher'), 'the last line: New, set in the launcher')
bots[16000005] = { name = 'Ayamea' }
local _, again = R.conversionCheck(q, true)
check(again[1].as == 'Ayameo', 'the next letter when the first is taken too: ' .. tostring(again[1].as))
bots[16000005] = nil

-- 5. the notice at log in: once, only when the kind changes, and only with squad mates
for i = #q.told, 1, -1 do q.told[i] = nil end
local login = override['xi.player.onGameIn']
check(type(login) == 'function', 'a log in hook')
super = function() return 'ok' end
check(login(q, false, false) == 'ok' and #q.timers == 1, 'a log in with the launcher deciding: the notice is looked at shortly after')
q.timers[1]()
text = told(q)
check(has(text, 'Squadmates are New now') and has(text, 'the first time you call it'), 'what changed: ' .. text)
check(has(text, 'Ayame: the name is held by a bot player of this world, so its character will be called Ayamea (its card keeps Ayame).'), 'each name clash, by name')
check(has(text, 'To switch back: the launcher: Rules > Squad > Squadmates, then close the game and PLAY.'), 'where to switch back')
check(q.vars[R.NOTICE_VAR] == 2, 'marked with the setting told of (2 New)')
local lines = #q.told
check(R.bodiesNotice(q) == false and #q.told == lines, 'never twice')
check(login(q, false, true) == 'ok' and #q.timers == 1, 'a zone change: nothing')
check(login(newPlayer(16000001, 'Ayame'), false, false) == 'ok', 'a bot logging in: nothing (no timer asked)')

local chose = newPlayer(23, 'Chose')
chose.vars[R.BODY_VAR] = 2
mates[11] = { charid = 23, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodiesNotice(chose) == false and #chose.told == 0 and chose.vars[R.NOTICE_VAR] == 2, 'it chose New before: nothing changes, nothing said, marked')
local none = newPlayer(24, 'Nobody')
check(R.bodiesNotice(none) == false and #none.told == 0 and none.vars[R.NOTICE_VAR] == 2, 'no squad mates: nothing said')
setting(1)
local wasNew = newPlayer(27, 'WasNew')
wasNew.vars[R.BODY_VAR] = 2
mates[12] = { charid = 27, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodiesNotice(wasNew) == true and has(told(wasNew), 'Squadmates are Classic now'), 'New chosen before, Classic set: told so')
setting(0)
-- (L4) a world first on Classic, then New: the change is told again
setting(1)
local later = newPlayer(31, 'Later')
mates[15] = { charid = 31, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodiesNotice(later) == false and later.vars[R.NOTICE_VAR] == 1, 'Classic at the start, its own rule Classic: nothing to tell, marked 1')
setting(2)
check(R.bodiesNotice(later) == true and has(table.concat(later.told, '\n'), 'Squadmates are New now'), 'the launcher set to New later: told now')
check(later.vars[R.NOTICE_VAR] == 2 and R.bodiesNotice(later) == false, '... marked 2, and not again')
setting(0)
local left = newPlayer(28, 'Left')
mates[13] = { charid = 28, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodiesNotice(left) == false and left.vars[R.NOTICE_VAR] == nil, 'left to each character: no notice, not marked (it comes when the launcher decides)')
check(login(left, false, false) == 'ok' and #left.timers == 0, '... and, no bot ever renamed here, the log in asks for nothing (as v0.4.29)')
serverVars[R.SEQ_VAR] = 1
check(login(left, false, false) == 'ok' and #left.timers == 1, '... once a bot was renamed in this world it looks for renamed friends')
left.timers[1]()
check(left.vars[R.NOTICE_VAR] == nil and #left.told == 0, '... and still no bodies notice, not marked')
serverVars[R.SEQ_VAR] = nil

-- 5b. (2026-12-17) an Era character's squad is New whatever the launcher says: the answers and the notice say so
xi.hardcore = { ERA = 6, ERA_LABEL = 'Era mode', mode = function(player) return player:getName() == 'Era' and 6 or 0 end }
setting(1)
local era = newPlayer(30, 'Era')
mates[15] = { charid = 30, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.bodyMode(era) == 'new' and R.bodiesNotice(era) == false and #era.told == 0 and era.vars[R.NOTICE_VAR] == 1, 'Era, the launcher on Classic: no "Squadmates are Classic now", marked: ' .. table.concat(era.told, ' | '))
check(R.setBodyMode(era, 'classic') == false and has(era.told[#era.told], 'Your squad comes as New (characters of their own). An Era squad always does, whatever the launcher says.'), '!recruit body says New and why: ' .. tostring(era.told[#era.told]))
R.conversionCheck(era)
check(has(era.told[#era.told], 'Your squad comes as New (characters of their own) (an Era squad always does).'), 'the conversion check too: ' .. tostring(era.told[#era.told]))
setting(2)
local lines = #era.told
check(R.bodiesNotice(era) == false and #era.told == lines, 'set to New later: nothing changes for it, nothing is said')
local plainOne = newPlayer(31, 'Plain')
setting(1)
check(R.setBodyMode(plainOne, '') == false and has(plainOne.told[1], 'Your squad comes as Classic (Trusts). That is set in the launcher'), 'anyone else: the launcher\'s, as before: ' .. tostring(plainOne.told[1]))
xi.hardcore = nil

-- 5c. (2026-12-17, soak) who was out when the player left: a Classic squad's characters do not come back at the log in, a New one's
-- do. An enlisted squadmate (Nanaa) and a recruited bot player with its card (Kupipi)
do
    local saved = { BotLogin, GetPlayerByID, BotPlace, BotLogout, BotLeaveParty, xi.v2, xi.squad.alliancesOn }
    local logins, logouts, left, players, T = {}, {}, {}, {}, os.time()
    BotLogin = function(id) logins[#logins + 1] = id return true end
    BotLogout = function(id) logouts[#logouts + 1] = id bots[id].online = false return true end
    BotLeaveParty = function(id) left[#left + 1] = id players[id].leader = nil end
    BotPlace = function() return true end
    GetPlayerByID = function(id) return players[id] end
    xi.v2 = { pace = { beside = function() return 1, 0, 1 end } }
    xi.squad.alliancesOn = function() return false end
    local function pass(n)
        for _ = 1, n or 1 do T = T + 100 R.tick(T) end
    end
    -- a player who left with both out, and is back; relog: they are still in the world (a quick log in again)
    local function back(id, name, choice, relog)
        for k in pairs(st) do st[k] = nil end
        for k in pairs(mates) do mates[k] = nil end
        logins, logouts, left = {}, {}, {}
        local who = newPlayer(id, name)
        who.isInMogHouse = function() return false end
        who.getPos = function() return { x = 0, y = 0, z = 0, rot = 0 } end
        who.getZoneID = function() return 100 end
        who.getParty = function() return {} end
        who.vars[R.BODY_VAR] = choice
        players = { [id] = who }
        for i, mateName in ipairs({ 'Nanaa', 'Kupipi' }) do
            local bot, mate = id * 100000 + 16000000 + i, id * 10 + i
            mates[mate] = { charid = id, slot = i, name = mateName, race = 7, face = 2, mjob = 6, sjob = 0 }
            bots[bot] = { name = mateName, online = relog or false }
            st[bot] = { owner = id, at = i, out = 1, name = mateName, mj = 6, ml = 10, sj = 0, sl = 0, ws = {}, mate = mate, rec = i - 1, built = 1, off = 0, snap = '', g = 0,
                seen = T, on = name, mn = mateName, lk = 7 * 256 + 2 }
            players[bot] = relog and { getID = function() return bot end, getName = function() return mateName end, isEngaged = function() return false end, isDead = function() return false end,
                leader = who, getPartyLeader = function(self) return self.leader end, getZoneID = function() return 100 end } or nil
        end
        return who, id * 100000 + 16000001, id * 100000 + 16000002
    end
    local function answer(who, zoning)
        return login(who, false, zoning or false)
    end

    for _, case in ipairs({ { 1, 2, 'the launcher on Classic' }, { 0, 1, 'left to each character, who chose Classic' } }) do
        setting(case[1])
        local who, a, b = back(32 + case[1], 'Back', case[2])
        pass() -- (a pass that sees the player before its log in is done)
        check(#logins == 0 and st[a].out == 0 and st[b].out == 0, case[3] .. ': no character comes back, the recruited bot player\'s neither')
        who, a, b = back(34 + case[1], 'Back', case[2])
        answer(who)
        check(st[a].out == 0 and st[b].out == 0, case[3] .. ': nobody is out once the log in is done')
        pass(3)
        check(#logins == 0 and R.mateOut(who, { id = who:getID() * 10 + 1, name = 'Nanaa', race = 7, face = 2 }) == false, '... and none comes later')
        local row = { id = who:getID() * 10 + 1, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
        local rowB = { id = who:getID() * 10 + 2, slot = 2, name = 'Kupipi', race = 7, face = 2, mjob = 6, sjob = 0 }
        local lines = #who.told
        check(R.callMate(who, row) == false and R.callMate(who, rowB) == false and #who.told == lines, '... called, both come as Trusts; nothing says "out as its character already"')
        check(st[a].mate ~= 0 and st[b].owner == who:getID(), '... their characters are the player\'s still')

        who, a, b = back(36 + case[1], 'Quick', case[2], true)
        answer(who)
        pass(3)
        check(st[a].out == 0 and #left == 2 and #logouts == 2 and #logins == 0, case[3] .. ', a quick log in again: the ones still in the world leave the party and go home: ' .. #left .. ' ' .. #logouts)
        who, a, b = back(38 + case[1], 'Zoner', case[2], true)
        answer(who, true)
        check(st[a].out == 1, '... on the way between areas nothing is sent home')
    end

    -- one the player calls by name in Classic comes, this time; not again at the next log in
    setting(1)
    local who, a = back(40, 'Byname', 1)
    answer(who)
    check(R.call(who, 'Nanaa') == true and st[a].out == 1, '(!recruit call Nanaa)')
    pass(2)
    check(#logins > 0 and st[a].out == 1, 'Classic, called by name with !recruit call: it comes')
    answer(who)
    check(st[a].out == 0, '... and stays home at the next log in')

    for _, case in ipairs({ { 2, 1, 'the launcher on New' }, { 0, 2, 'left to each character, who chose New' } }) do
        setting(case[1])
        local w, c, d = back(42 + case[1], 'Newone', case[2])
        answer(w)
        pass()
        check(#logins == 2 and st[c].out == 1 and st[d].out == 1, case[3] .. ': both come back, as before: ' .. #logins)
    end

    BotLogin, GetPlayerByID, BotPlace, BotLogout, BotLeaveParty, xi.v2, xi.squad.alliancesOn = unpack(saved, 1, 7)
    for k in pairs(st) do st[k] = nil end
    for k in pairs(mates) do mates[k] = nil end
end

-- 6. Classic as before (left to each character): a mate comes as a Trust, nobody is enlisted
local enlisted = {}
R.enlist = function(_, word) enlisted[#enlisted + 1] = word; return false end
setting(0)
local classic = newPlayer(29, 'Classic')
mates[14] = { charid = 29, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
local plain = { id = 14, slot = 1, name = 'Nanaa', race = 7, face = 2, mjob = 6, sjob = 0 }
check(R.callMate(classic, plain) == false and #enlisted == 0, 'own rule, Classic: a Trust, nobody enlisted')
setting(1)
check(R.callMate(classic, plain) == false and #enlisted == 0, 'the launcher\'s Classic: the same')
setting(2)
check(R.callMate(classic, plain) == false and enlisted[1] == '1', 'the launcher\'s New: enlisted at its call')

for _, path in ipairs({ STATE, STATE .. '.bak', STATE .. '.tmp' }) do os.remove(path) end
io.write(string.format('test_squad_recruits_bodies: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
