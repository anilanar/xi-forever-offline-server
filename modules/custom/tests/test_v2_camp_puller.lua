-- Squadmates V2, the camp (2026-12-12, Discord Altair "V2 puller ignoring squad Healer MP / Others MP % conditions" and blitz
-- "Camp opener spell dropdown only displays Auto", Fight radius, Next pull at): a squad mate out as a character (New) pulls by
-- the camp's rules. The real squad.lua, v2/party.lua, v2/member.lua and the pull part of bots.lua run together, with stand-ins
-- for the engine; no server, no database, nothing is written.
--   luajit test_v2_camp_puller.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                  <server>/scripts/enum/job_ability.lua <server>/sql
-- The stand-ins are those of test_squad_item_commands.lua: this file runs that file's set-up part and continues.
arg[0] = arg[0] or string.format('%s/../tests/test_v2_camp_puller.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local f = assert(io.open(here .. '/test_squad_item_commands.lua', 'rb'))
local base = f:read('*a'):gsub('\r\n', '\n')
f:close()
local cut = assert(base:find('\n%-%- =+ give\n'), 'test_squad_item_commands.lua: the first section was not found')
local prefix = base:sub(1, cut):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)

local body = [==[
do
local camps, campTick = H.camps, H.campTick
assert(type(camps) == 'table', 'squad.lua without the camp test hooks')
local LUA_DIR = arg[1]
local OWNER, WARP, WHMB, BRDB, INVITED = 4, 21000001, 21000002, 21000003, 21000009
local WHM, BRD = 3, 10
rawset(xi, 'job', { WAR = 1, WHM = WHM, BLM = 4, RDM = 5, BRD = BRD, NIN = 13 })
rawset(xi, 'effect', { COPY_IMAGE = 66, SNEAK = 71 })
rawset(xi, 'recast', { ITEM = 0, MAGIC = 1, ABILITY = 2 })
rawset(xi, 'animation', { NONE = 0, HEALING = 33 })
BotIsBot = function(id) return id >= 21000000 end

-- the cards: War (7), Whm (8), Brd (9) of player 4; INVITED has none. The real member.lua and party.lua read them
local CARD = { [WARP] = 7, [WHMB] = 8, [BRDB] = 9 }
rawset(xi, 'recruits', {
    mateOf = function(id) return CARD[id] end,
    ownerOf = function(id) return CARD[id] and OWNER or nil end,
})
rawset(xi, 'v2', {})
assert(loadfile(LUA_DIR .. '/../v2/member.lua'))()
assert(loadfile(LUA_DIR .. '/../v2/party.lua'))()

local MOBS = {}
local function monster(id, name, x, target)
    local m = { x = x or 30, alive = true, hpp = 100, target = target }
    function m:getID() return id end
    function m:getTargID() return id end
    function m:getName() return name end
    function m:getHPP() return self.hpp end
    function m:isAlive() return self.alive end
    function m:getTarget() return rawget(self, 'target') end
    function m:isEngaged() return rawget(self, 'target') ~= nil end
    function m:isNM() return false end
    function m:getAllegiance() return 0 end
    function m:getObjType() return xi.objType.MOB end
    function m:getMainLvl() return 70 end
    function m:getPos() return { x = self.x, y = 0, z = 0 } end
    MOBS[id] = m
    return setmetatable(m, { __index = function() return function() return 0 end end })
end
GetMobByID = function(id) return MOBS[id] or MOBS[id % 4096] end

local function character(id, name, job, hpp, mpp)
    local c = { hpp = hpp or 100, mpp = mpp or 100, vars = {}, x = 0, anim = 0, alive = true, learned = {}, sub = 0, subLvl = 0, effects = {}, recast = {} }
    function c:getID() return id end
    function c:getName() return name end
    function c:getPacketName() return '' end -- (a character's packet name is not its name)
    function c:getObjType() return xi.objType.PC end
    function c:getZoneID() return 116 end
    function c:getMainJob() return job end
    function c:getMainLvl() return 75 end
    function c:getSubJob() return self.sub end
    function c:getSubLvl() return self.subLvl end
    function c:hasStatusEffect(e) return self.effects[e] == true end
    function c:hasRecast(_, s) return self.recast[s] == true end
    function c:isAlive() return self.alive end
    function c:getHP() return self.hpp end
    function c:getMaxHP() return 100 end
    function c:getHPP() return self.hpp end
    function c:getMP() return self.mpp end
    function c:getMaxMP() return job == 1 and 0 or 100 end
    function c:getMPP() return self.mpp end
    function c:getAnimation() return self.anim end
    function c:isEngaged() return rawget(self, 'target') ~= nil end
    function c:getTarget() return rawget(self, 'target') end
    function c:getLocalVar(k) return self.vars[k] or 0 end
    function c:setLocalVar(k, v) self.vars[k] = v end
    function c:getPos() return { x = self.x, y = 0, z = 0 } end
    function c:checkDistance(o) return math.abs(self.x - o.x) end
    function c:hasSpell(s) return self.learned[s] == true end
    return setmetatable(c, { __index = function() return function() return 0 end end })
end

local FOES = {}
SquadPartyFoes = function() return #FOES, FOES[1] and FOES[1]:getName() or '', FOES[1] and FOES[1]:getTargID() or 0 end

local pullable = monster(99, 'Goblin Thug', 30)

-- the camp of player 4 with these characters; puller: a character id
local function world(members, puller)
    local p = reset({})
    W.squad = {
        { id = 7, slot = 1, name = 'War', mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 75, exp = 0 } }, equip = {}, race = 1, face = 0 },
        { id = 8, slot = 2, name = 'Whm', mjob = WHM, sjob = 0, jobs = { [WHM] = { level = 75, exp = 0 } }, equip = {}, race = 1, face = 0 },
        { id = 9, slot = 3, name = 'Brd', mjob = BRD, sjob = 0, jobs = { [BRD] = { level = 75, exp = 0 } }, equip = {}, race = 1, face = 0 },
    }
    local all = { p }
    for _, m in ipairs(members) do all[#all + 1] = m end
    p.lv, p.zone, p.y = {}, 116, 0
    function p:getParty() return all end
    function p:getPartyWithTrusts() return all end
    function p:isEngaged() return false end
    function p:getZoneID() return self.zone end
    function p:getHP() return 100 end
    function p:getMaxHP() return 100 end
    function p:getMP() return 0 end
    function p:getMaxMP() return 0 end
    function p:getAnimation() return 0 end
    function p:getPos() return { x = 0, y = self.y, z = 0, rot = 0 } end
    function p:getXPos() return 0 end
    function p:getYPos() return self.y end
    function p:getZPos() return 0 end
    function p:getLocalVar(k) return self.lv[k] or 0 end
    function p:setLocalVar(k, v) self.lv[k] = v end
    local zone = { mobs = { pullable } }
    function zone:getMobs() return self.mobs end
    function zone:getPlayers() return all end
    function p:getZone() return zone end
    pullable.target, pullable.alive, pullable.x = nil, true, 30
    FOES = {}
    camps[p:getID()] = { zone = 116, x = 0, y = 0, z = 0, puller = 0, pullerBot = puller, state = 'idle', pulls = 0, nextPull = 0 }
    return p, camps[p:getID()]
end

-- Altair's settings (the report's screenshot)
local function altair(p)
    p.vars.SQUAD_PULL_HEALER_MP = 60
    p.vars.SQUAD_CAMP_OTHERS_MP = 41
    p.vars.SQUAD_CAMP_READY_HP = 61
end

-- the pull part of bots.lua, with the engine's bot functions written down
local DID = {}
for _, name in ipairs({ 'BotHeal', 'BotAttackOff', 'BotAttack', 'BotFollow', 'BotMoveTo', 'BotStop', 'BotShoot' }) do
    _G[name] = function(id) DID[#DID + 1] = name .. ' ' .. id; return true end
end
local SPOT, CASTS, CAST_OK, CASTING = nil, {}, true, false
BotMoveTo = function(id, x, y, z) DID[#DID + 1] = 'BotMoveTo ' .. id; SPOT = { x = x, y = y, z = z }; return true end
BotIsMoving = function() return false end
BotCast = function(_, spell) if CAST_OK then CASTS[#CASTS + 1] = spell end return CAST_OK end
rawset(xi, 'bots', { isCasting = function() return CASTING end })
local TALK = {}
local function did(name) for _, d in ipairs(DID) do if d:find(name .. ' ', 1, true) then return true end end return false end
local src
do
    local h = assert(io.open(LUA_DIR .. '/bots.lua', 'rb'))
    src = h:read('*a'):gsub('\r\n', '\n')
    h:close()
end
local function part(from, to)
    local a = assert(src:find(from, 1, true), 'bots.lua: not found: ' .. from)
    local b = assert(src:find(to, a, true), 'bots.lua: not found: ' .. to)
    return src:sub(a, b - 1)
end
local campOf, campTarget, campPullTurn = assert((loadstring or load)('local TALK = ...\nlocal function chat(_, _, t) TALK[#TALK + 1] = t end\nlocal partyPlay = nil\n' ..
    part('local CAMP_FIGHT = 20', '-- what to fight at camp') .. part('local function campTarget(', '-- its own spot around the camp') ..
    part('-- the bot puller, once a second', '\nlocal think\n'):gsub('^', function() return src:find('local function campPullOver', 1, true)
        and part('local function campPullOver', '-- the bot puller, once a second') or '' end, 1) ..
    '\nreturn campOf, campTarget, campPullTurn', '=bots.lua camp'))(TALK)

-- one think of the puller. True when it is out on a pull
local function turn(p, bot, st)
    local c = campOf(p)
    return campPullTurn(bot, st, p, c)
end

section('the review of 2026-12-12')
do
    local war, whm = character(WARP, 'War', 1), character(WHMB, 'Whm', WHM)
    function whm:getMainLvl() return 40 end
    local p, c = world({ war, whm }, WARP)
    function p:getMainLvl() return 75 end
    local lvl, who = squadCampBase(p)
    check('the pull level counts from the lowest character too', lvl == 40 and who == 'Whm', tostring(lvl) .. ' ' .. tostring(who))
    function whm:getZoneID() return 230 end
    whm.hpp = 1
    lvl = squadCampBase(p)
    check('one at its Home Point does not count', lvl == 75, tostring(lvl))
    check('and the pull does not wait for it', turn(p, war, {}) == true, c.waitText)
    c.state, c.homeAt, c.nextPull = 'idle', 1, os.time() + 60
    xi.squad.campNextPull(p, war, false)
    check('a pull that was given up leaves no old time at camp', c.homeAt == nil)

    local said = {}
    function p:printToPlayer(t) said[#said + 1] = t end
    function p:getLevelCap() return 75 end
    local add, new = AddSquadExp, SquadNewSpells
    AddSquadExp = function() return { gained = 1, level = 41 } end
    SquadNewSpells = function() return {} end
    pcall(xi.squad.grantExp, p, whm, 8, 100)
    AddSquadExp, SquadNewSpells = add, new
    check('a level up says whose it is', said[1] == 'Whm reaches level 41!', said[1])
end

section('U1: no pull while the party is low (Altair: Ready HP 60, Healer MP 60, Others MP 40)')
for _, case in ipairs({
    { 'the White Mage at 59% MP', { whm = 59 }, false, 'Whm' },
    { 'the White Mage at 60% MP', { whm = 60 }, true },
    { 'the Bard at 39% MP', { brd = 39 }, false, 'Brd' },
    { 'the Bard at 40% MP, under the Healer MP line', { brd = 40 }, true },
    { 'the White Mage at 59% HP', { whmHp = 59 }, false, 'Whm' },
    { 'the puller itself at 59% HP', { warHp = 59 }, false, 'War' },
    { 'the puller at 65% HP (before: never under 70%)', { warHp = 65 }, true },
}) do
    local low = case[2]
    local war = character(WARP, 'War', 1, low.warHp)
    local whm = character(WHMB, 'Whm', WHM, low.whmHp, low.whm)
    local brd = character(BRDB, 'Brd', BRD, 100, low.brd)
    local p, c = world({ war, whm, brd }, WARP)
    altair(p)
    local st = {}
    local out = turn(p, war, st)
    check(out == case[3] and (st.pull ~= nil) == case[3], case[1] .. ': pull ' .. tostring(case[3]))
    if case[4] then
        check(has(tostring(c.waitText), 'waiting for ' .. case[4]), case[1] .. ': the reason names it: ' .. tostring(c.waitText))
    else
        check(c.waitText == nil and c.state == 'pulling' and c.pulls == 1, case[1] .. ': no wait, the camp is pulling')
    end
end

do
    local war, whm = character(WARP, 'War', 1), character(WHMB, 'Whm', WHM, 100, 70)
    whm.anim = 33
    local p = world({ war, whm }, WARP)
    altair(p)
    check(turn(p, war, {}), 'a mate that sits at 70% MP is ready at its line, not only at 100%')
    local guest = character(INVITED, 'Guest', WHM, 100, 70)
    guest.anim = 33
    p = world({ war, guest }, WARP)
    altair(p)
    check(not turn(p, war, {}), 'an invited bot keeps its rule: a resting one is waited for until full')
end

section('U1: the pause after a fight, and the mate the camp waits for sits down')
do
    local war, whm = character(WARP, 'War', 1), character(WHMB, 'Whm', WHM, 100, 80)
    local p, c = world({ war, whm }, WARP)
    c.state = 'fighting'
    local now = os.time()
    check(not turn(p, war, {}) and c.state == 'idle', 'the fight is over: not at once')
    check(c.nextPull >= now + 4 and c.nextPull <= now + 9, 'a pause of 4-8 seconds from the end of the fight, got ' .. tostring(c.nextPull - now))
    c.nextPull = 0
    p.vars.SQUAD_PULL_HEALER_MP = 90
    check(not turn(p, war, {}) and c.waitIds[WHMB] == true, 'Healer MP 90%, the mate at 80%: waited for, and told to sit')
    whm.mpp, c.nextPull = 95, 0
    check(turn(p, war, {}) and c.waitIds == nil, 'at 95% the pull starts and nobody is asked to sit')
    check(src:find('local low = awaited or', 1, true) ~= nil, 'bots.lua: the awaited one sits above its own lines too')
end

section('its own gambit rules wait while it is out (Discord Robbie: the Bard sang on its way back)')
do
    local brd = character(BRDB, 'Brd', BRD)
    local now = os.time()
    xi.bots.holdForPull(brd, true)
    local till = brd:getLocalVar('GAMBIT_PULLING')
    check(till > now + 1 and till <= os.time() + 5, 'out: the hold lies a few seconds ahead (a pull that just stops cannot hold it for long)')
    xi.bots.holdForPull(brd, false)
    check(brd:getLocalVar('GAMBIT_PULLING') == 0, 'the pull is over: its rules run again at once')
    check(src:find('xi.bots.holdForPull(bot, pulling and st.pull ~= nil)', 1, true) ~= nil, 'bots.lua: set after every turn of the pull')
    local h = assert(io.open(LUA_DIR .. '/../../../src/map/ai/controllers/gambit_char_controller.cpp', 'rb'))
    local cpp = h:read('*a')
    h:close()
    local at = cpp:find('CGambitCharController::Tick', 1, true)
    local hold = cpp:find('GetLocalVar("GAMBIT_PULLING") > now', at, true)
    check(hold ~= nil and hold < cpp:find('BeginHostTick', at, true), 'the engine reads it before any rule, the wake pass and a walk-in')
end

section('a pull from start to end')
do
    local war, whm = character(WARP, 'War', 1), character(WHMB, 'Whm', WHM)
    local p, c = world({ war, whm }, WARP)
    local st = {}
    DID = {}
    check(turn(p, war, st) and did('BotHeal'), 'it stands up and goes')
    check(turn(p, war, st) and did('BotFollow'), 'it walks to the monster')
    pullable.target, war.x, pullable.x = war, 30, 30
    DID = {}
    check(turn(p, war, st) and st.pull.phase == 'back', 'the monster is on it: back to camp')
    check(did('BotMoveTo'), '... and it runs on that same turn (2026-12-14, Discord Jaymz: it stood still a second)')
    check(turn(p, war, st) and did('BotMoveTo'), 'on its way back')
    war.x, pullable.x = 3, 5
    check(not turn(p, war, st) and st.pull == nil and c.state == 'fighting', 'home: the camp fights')
    check(p.lv.SQUAD_CAMP_FOCUS == 99 and p.lv.SQUAD_ATTACK_TARGET == 99, 'the monster is the camp\'s, also while you rest')
    FOES = { pullable }
    check(not turn(p, war, st) and c.state == 'fighting', 'no new pull in the fight')
    pullable.alive, pullable.target, FOES = false, nil, {}
    check(not turn(p, war, st) and c.state == 'idle' and c.nextPull > os.time(), 'dead: the pause starts now')
    pullable.alive, c.nextPull = true, 0
    c.paused = true
    check(not turn(p, war, st) and st.pull == nil, 'paused: no pull')
end

section('U4: the Fight radius')
do
    local war, whm = character(WARP, 'War', 1), character(WHMB, 'Whm', WHM)
    local p, c = world({ war, whm }, WARP)
    local foe = monster(50, 'Orc', 15, whm)
    FOES = { foe }
    check(campTarget(p, campOf(p), {}) == foe, 'unset (20): a monster at 15 yalms is fought')
    p.vars.SQUAD_CAMP_FIGHT = 10
    check(campTarget(p, campOf(p), {}) == nil, '10: not yet at 15 yalms')
    check(not turn(p, war, {}), 'and no new pull while it is on the party')
    foe.x = 9
    check(campTarget(p, campOf(p), {}) == foe, '10: fought at 9 yalms')
    foe.x, c.state, c.homeAt = 15, 'fighting', os.time()
    check(campTarget(p, campOf(p), {}) == nil, 'just brought home, still at 15: it may come closer')
    c.homeAt = os.time() - 8
    check(campTarget(p, campOf(p), {}) == foe, 'it stopped there: fought anyway after 8 seconds')
end

section('U5: Next pull at')
for _, case in ipairs({ { 'off', 0, 10, false }, { 'above it', 40, 41, false }, { 'at it', 40, 40, true }, { 'on the puller', 40, 20, false, true },
                        { 'the healer is low', 40, 20, false, false, 30 }, { 'a second monster', 40, 20, false, false, nil, true } }) do
    local war, whm, brd = character(WARP, 'War', 1), character(WHMB, 'Whm', WHM, 100, case[6]), character(BRDB, 'Brd', BRD)
    local p, c = world({ war, whm, brd }, WARP)
    altair(p)
    p.vars.SQUAD_PULL_AT_HP = case[2]
    local foe = monster(60, 'Orcish Fighter', 5, case[5] and war or brd)
    foe.hpp, war.target, brd.target = case[3], foe, foe
    FOES = { foe, case[7] and monster(61, 'Orcish Grunt', 6, brd) or nil }
    c.state = 'fighting'
    DID = {}
    check(turn(p, war, {}) == case[4], 'Next pull at, ' .. case[1] .. ': pull ' .. tostring(case[4]))
    check(did('BotAttackOff') == case[4], case[1] .. ': it leaves the fight only for a pull')
end

section('U3: the opener is kept where the puller reads it')
do
    local brd = character(BRDB, 'Brd', BRD)
    local p = world({ brd }, BRDB)
    run(p, 'camp', 'opener', 'ranged')
    check(p.vars.SQUAD_PULLOPEN_9 == 1 and p.vars['SQUAD_PULLOPEN_' .. BRDB] == nil, 'a mate\'s body: under its card')
    check(xi.v2.member.settingsId(brd, p) == 9, 'the id bots_party.lua reads is the same')
    check(SQUAD_CAMPX.openerLine(p) == 'squadpanel:pullopen|1', 'the menu shows it')
    p.vars.SQUAD_PULLSPELL_9 = 376
    check(SQUAD_CAMPX.pullSpellLine(p) == 'squadpanel:pullspell|376', 'and the spell')
    local guest = character(INVITED, 'Guest', BRD)
    p = world({ guest }, INVITED)
    run(p, 'camp', 'opener', 'spell')
    check(p.vars['SQUAD_PULLOPEN_' .. INVITED] == 2, 'an invited bot: its character id, as before')
end

section('U2: the Opener spell list of a character')
do
    package.loaded['modules/custom/lua/core_spell_data'] = {
        SPELL = {
            FOE_REQUIEM = { id = 368, target = 4, skill = 'singing', lv = { [BRD] = 7 } },
            FOE_LULLABY = { id = 463, target = 4, skill = 'singing', lv = { [BRD] = 16 } },
            FOE_REQUIEM_VII = { id = 374, target = 4, skill = 'singing', lv = { [BRD] = 76 } },
            VALOR_MINUET = { id = 394, target = 3, skill = 'singing', lv = { [BRD] = 3 } },
            CURE = { id = 1, target = 95, skill = 'healing', lv = { [BRD] = 1 } },
            SPROUT_SMACK = { id = 597, target = 4, skill = 'blue', lv = { [BRD] = 1 } },
            DIA = { id = 23, target = 4, skill = 'enfeebling', lv = { [WHM] = 3 } },
        },
        ABILITY = {},
    }
    local brd = character(BRDB, 'Brd', BRD)
    for _, id in ipairs({ 368, 374, 394, 1, 597, 23 }) do brd.learned[id] = true end
    local p, c = world({ brd }, BRDB)
    local line = SQUAD_CAMPX.pullSpellsLines(SQUAD_CAMPX.pullSpellChoices(p))[1]
    check(line == 'squadpanel:pullspells|1/1|368=foe_requiem', 'learned, reached, goes on a monster only: ' .. tostring(line))
    brd.learned[463] = true
    check(#SQUAD_CAMPX.pullSpellChoices(p) == 1, 'the list is kept for a while (the menu asks every second)')
    c.spellList.till = 0
    check(#SQUAD_CAMPX.pullSpellChoices(p) == 2, 'then a newly learned song is there')
    c.pullerBot = INVITED
    check(#SQUAD_CAMPX.pullSpellChoices(p) == 0, 'the puller is not here: empty, no error')
    package.loaded['modules/custom/lua/core_spell_data'] = nil
end

-- a pull under way: the puller is out at x, the monster free at 30
local function out(sub, subLvl)
    local war, whm, brd = character(WARP, 'War', 1), character(WHMB, 'Whm', WHM), character(BRDB, 'Brd', BRD)
    war.sub, war.subLvl = sub or 0, subLvl or 0
    local p, c = world({ war, whm, brd }, WARP)
    local st = {}
    DID, CASTS, SPOT = {}, {}, nil
    while #TALK > 0 do table.remove(TALK) end
    check(turn(p, war, st), '(the pull starts)')
    return p, c, war, brd, st
end

section('the camp is attacked while the puller is on its way out')
do
    local p, c, war, brd, st = out()
    war.x = 10
    check(turn(p, war, st), 'nothing at camp: it goes on')
    local add = monster(51, 'Orc', 3, brd)
    FOES = { add }
    check(not turn(p, war, st) and st.pull == nil and c.state == 'fighting', 'a monster comes for the party: it drops the pull')
    check(SPOT ~= nil and SPOT.x == 0 and has(p.printed[#p.printed], 'under attack'), 'it runs back and says why')
    check(campTarget(p, campOf(p), st) == add, 'and helps with that one')
    check(not turn(p, war, st), 'no new pull while it lives')

    p, c, war, brd, st = out()
    pullable.target, FOES = war, { monster(52, 'Orc', 3, brd) }
    check(turn(p, war, st) and st.pull.phase == 'back', 'it already has its monster: it brings it home')

    p, c, war, brd, st = out()
    FOES = { monster(53, 'Orc', 3, brd) } -- (an early pull: this one was there when it left)
    check(turn(p, war, st) and turn(p, war, st), 'the one the others are finishing does not call it back')
    FOES[2] = monster(54, 'Orc', 3, brd)
    check(not turn(p, war, st), 'a second one does')
end

section('a detour has a limit: the pull range and 25 yalms more')
do
    local p, c, war, _, st = out()
    p.vars.SQUAD_PULL_RANGE = 120
    war.x = 145
    check(turn(p, war, st), '145 yalms out with pull range 120: still on its way')
    war.x = 146
    check(not turn(p, war, st) and st.pull == nil and c.state == 'idle', '146: it gives up')
    check(SPOT.x == 0 and has(p.printed[#p.printed], 'too far round'), 'it comes back and says so')
    c.nextPull, war.x = 0, 0
    check(not turn(p, war, st), 'that monster is left alone')
    c.skip[99], c.nextPull = os.time() - 1, 0
    check(turn(p, war, st), 'for two minutes')
end

section('a puller that stands still on its way out (2026-12-13, Discord blitz)')
do
    local clock, realTime = os.time(), os.time
    os.time = function() return clock end
    local function go(p, war, st, seconds, step)
        local on = true
        for _ = 1, seconds do
            clock = clock + 1
            war.x = war.x + (step or 0)
            on = turn(p, war, st)
        end
        return on
    end
    local lines, rawPrint = {}, print
    print = function(s) lines[#lines + 1] = s end
    local p, c, war, _, st = out()
    war.x = 5
    check(turn(p, war, st), '(on its way)')
    DID = {}
    check(go(p, war, st, 7) and not did('BotStop'), '7 s on one spot: nothing yet')
    check(go(p, war, st, 1) and did('BotStop') and DID[#DID]:find('BotFollow', 1, true), '8 s: it plans its way again and walks')
    check(has(lines[#lines], 'stood still for 8 s at 5.0, 0.0, 0.0, 25 yalms from Goblin Thug'), 'the log says where: ' .. tostring(lines[#lines]))
    DID = {}
    check(go(p, war, st, 7) and not did('BotStop'), 'once, not every second')
    check(not go(p, war, st, 1) and st.pull == nil and c.state == 'idle', '16 s: it gives this monster up')
    check(has(p.printed[#p.printed], 'trying another one') and has(lines[#lines], 'left alone for 2 minutes'), 'it says so, and so does the log')
    c.nextPull, war.x = 0, 0
    check(not turn(p, war, st), 'that monster is left alone')

    p, c, war, _, st = out()
    check(go(p, war, st, 16, 5) and st.pull ~= nil and war.x == 80 and not did('BotStop'), 'walking, also away from the monster: never stuck')
    p, c, war, _, st = out()
    go(p, war, st, 10)
    check(go(p, war, st, 3, 3) and go(p, war, st, 7) and st.pull ~= nil, 'it got going again: the count starts over')
    p, c, war, _, st = out()
    st.pull.prepTill, CASTING = clock + 30, true
    check(go(p, war, st, 20) and st.pull ~= nil and not did('BotStop'), 'casting before the pull is not standing still')
    CASTING = false
    p, c, war, _, st = out()
    pullable.target, FOES = war, {}
    check(go(p, war, st, 20) and st.pull.phase == 'back', 'the way home is not counted')
    os.time, print = realTime, rawPrint
end

section('a percent sign in a log line (2026-12-13, Discord blitz)')
do
    local h = assert(io.open(LUA_DIR .. '/squad.lua', 'rb'))
    local s = h:read('*a'):gsub('\r\n', '\n')
    h:close()
    local a = assert(s:find('if SQUAD_PRINT_RAW == nil then', 1, true))
    local b = assert(s:find('\n%-%-%-%-%-', a))
    local got
    local env = { print = function(x) got = x end, select = select, tostring = tostring, table = table }
    setfenv(assert(loadstring(s:sub(a, b))), env)()
    env.print('Colibri is at 50% (setting 50%) {x}')
    check(got == 'Colibri is at 50%% (setting 50%%) x', 'doubled for the server, which reads the line as a template: ' .. tostring(got))
    check(select(2, pcall(string.format, got)) == 'Colibri is at 50% (setting 50%) x', 'so the log shows it as written')
end

section('a monster that stops short of the camp is drawn in')
do
    local p, c, war, _, st = out()
    pullable.target = war
    turn(p, war, st)
    war.x, pullable.x = 2, 18
    check(turn(p, war, st) and st.pull.drag ~= nil and SPOT.x == -16, 'home, the monster 18 yalms away: it runs 16 yalms past the camp')
    FOES = { pullable }
    check(campTarget(p, campOf(p), {}) == nil, 'nobody runs out to it meanwhile')
    war.x = -16
    check(turn(p, war, st) and st.pull.drag ~= nil, 'it stands there while the monster comes')
    pullable.x, SPOT = 9, nil
    check(turn(p, war, st) and st.pull.drag == nil and SPOT.x == 0, 'the monster is at camp: it runs back')
    check(campTarget(p, campOf(p), {}) == pullable, 'and the others take it')
    war.x = 2
    check(not turn(p, war, st) and c.state == 'fighting', 'home: the fight')

    p, c, war, _, st = out()
    pullable.target = war
    turn(p, war, st)
    war.x, pullable.x = 2, 18
    for try = 1, 2 do
        check(turn(p, war, st) and st.pull.drag ~= nil, 'try ' .. try)
        st.pull.drag.till = os.time()
    end
    check(not turn(p, war, st) and c.state == 'fighting', 'after two tries it is fought where it stands')

    p, c, war, _, st = out()
    pullable.target = war
    turn(p, war, st)
    war.x, pullable.x, war.hpp = 20, 30, 35
    turn(p, war, st)
    turn(p, war, st)
    local said = 0
    for _, t in ipairs(TALK) do said = said + (t == 'too hurt, help!' and 1 or 0) end
    check(said == 1, 'badly hurt: it asks for help once, not every second')
    war.x, pullable.x = 2, 18
    check(not turn(p, war, st) and c.state == 'fighting', 'and it does not run past the camp')
end

section('Utsusemi before the pull, not Monomi (2026-12-14)')
do
    local p, _, war, _, st = out(13, 37)
    war.learned, war.effects = { [338] = true, [318] = true }, {}
    CAST_OK = false
    check(turn(p, war, st) and #CASTS == 0 and not did('BotFollow'), 'still getting up from its rest: it waits')
    CAST_OK = true
    check(turn(p, war, st) and CASTS[1] == 338, 'Utsusemi: Ichi')
    CASTING, st.pull.castAt = true, 0
    check(turn(p, war, st) and #CASTS == 1 and not did('BotFollow'), 'it stands while it casts')
    CASTING, war.effects[66] = false, true
    check(turn(p, war, st) and #CASTS == 1 and did('BotFollow'), 'then off it goes: no Monomi, though it knows it')

    p, _, war, _, st = out(13, 37)
    war.learned, war.effects = { [338] = true, [318] = true }, {}
    turn(p, war, st)
    st.pull.castAt = 0
    check(turn(p, war, st) and #CASTS == 1 and did('BotFollow'), 'Utsusemi failed (no tools): no second try, off it goes')

    for _, case in ipairs({ { 'support Ninja under 12', 13, 11, { [338] = true } }, { 'not learned', 13, 37, {} },
                            { 'no Ninja', WHM, 37, { [338] = true } }, { 'on recast', 13, 20, { [338] = true }, true } }) do
        p, _, war, _, st = out(case[2], case[3])
        war.learned, war.recast = case[4], case[5] and { [338] = true } or {}
        check(turn(p, war, st) and #CASTS == 0 and did('BotFollow'), case[1] .. ': it goes at once')
    end

    p, _, war, _, st = out(13, 37)
    war.learned, CASTING = { [338] = true }, true
    turn(p, war, st)
    st.pull.prepTill = os.time()
    check(turn(p, war, st) and did('BotFollow'), 'never longer than 12 seconds')
    CASTING = false
end

section('the puller comes back the other way: New to Classic and back (2026-12-13, Discord Jaymz)')
do
    local war = character(WARP, 'War', 1)
    local p, c = world({ war }, WARP)
    c.paused = true
    xi.squad.campKeep(p)
    check(c.pullerBot == WARP and c.puller == 0, 'out as a character: it stays the puller')
    local all = p:getParty()
    all[2] = nil
    c.keepAt = 0
    xi.squad.campKeep(p)
    check(c.pullerBot == WARP, 'dismissed: remembered')
    local trust = character(500, 'War', 1)
    function trust:getObjType() return xi.objType.TRUST end
    trust.vars.SQUAD_ID = 7
    all[2], CARD[WARP], c.keepAt = trust, nil, 0
    xi.squad.campKeep(p)
    check(c.puller == 7 and c.pullerBot == nil and c.paused == true, 'called as a Trust: its card pulls, still paused')
    CARD[WARP], all[2], c.keepAt = 7, war, 0
    xi.squad.campKeep(p)
    check(c.puller == 0 and c.pullerBot == WARP, 'and a character again')
    all[2] = character(WHMB, 'Whm', WHM)
    c.keepAt = 0
    xi.squad.campKeep(p)
    check(c.pullerBot == WARP and c.puller == 0, 'another mate does not take its place')
    c.pullerBot, c.pullerCard, c.keepAt = INVITED, nil, 0
    xi.squad.campKeep(p)
    check(c.pullerBot == INVITED, 'an invited bot has no card: left alone')
    c.pullerBot, c.puller, c.keepAt = nil, 0, 0
    xi.squad.campKeep(p)
    check(c.puller == 0 and c.pullerBot == nil, 'you pull: nothing changes')
end

section('E1, E2: a new camp keeps the puller; the camp is looked after without a Trust mate')
do
    local war = character(WARP, 'War', 1)
    local p = world({ war }, WARP)
    run(p, 'camp')
    local c = camps[p:getID()]
    check(c.pullerBot == WARP and c.paused == true, '!squad camp: the same puller, paused')
    p.y = 30
    xi.squad.campKeep(p)
    c.keepAt, c.floorAt = 0, os.time() - 6
    xi.squad.campKeep(p)
    check(c.y == 30, 'you stand on another floor: the camp moves there')
    c.paused, c.state, c.beatAt, c.keepAt = false, 'pulling', os.time() - 11, 0
    xi.squad.campKeep(p)
    check(c.state == 'idle', 'the puller went silent on its way: the camp is not "pulling" for ever')
    p.zone, c.keepAt = 117, 0
    xi.squad.campKeep(p)
    check(camps[p:getID()] == nil and has(p.printed[#p.printed], 'Camp lifted'), 'you left the area: the camp is lifted')
    xi.squad.campKeep(p)
end
end

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]

local chunk, err = (loadstring or load)(prefix .. body, '=test_v2_camp_puller')
assert(chunk, err)
chunk()
