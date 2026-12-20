-- Cipher looks through squad.lua itself (2026-12-03): !squad cipher, !squad give, a Cipher traded to a mate, the
-- sheet's lines for the Squads menu, a deleted mate, and above all the call of a mate: the look must reach
-- SpawnSquadMate (cipher = model) and be marked on the mate. The real squad.lua (its test hooks) and the real
-- squad_ciphers.lua, with the item functions from the repository's SQL seed files (squad_item_names_fixture.lua) and
-- stand-ins for the player, the mate and the map server's functions. No server, no database; nothing is written.
--   luajit test_squad_ciphers_wiring.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                        <server>/scripts/enum/job_ability.lua <server>/sql
local LUA, GAMBITS, JA_ENUM, SQL = arg[1], arg[2], arg[3], arg[4]
assert(LUA and GAMBITS and JA_ENUM and SQL, 'usage: test_squad_ciphers_wiring.lua <lua folder> gambits.lua job_ability.lua <sql>')
local here = (arg[0]:match('^(.*)[/\\][^/\\]*$') or '.')
local F = dofile(here .. '/squad_item_names_fixture.lua').load(SQL)

local passed, failed = 0, 0
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end
local function section(n) io.write('\n== ', n, '\n') end
local function has(text, needle) return tostring(text):find(needle, 1, true) ~= nil end

local LOG = {}
print = function(...) local p = {} for i = 1, select('#', ...) do p[#p + 1] = tostring((select(i, ...))) end LOG[#LOG + 1] = table.concat(p, '\t') end

-- ---------------------------------------------------------------- the server bits squad.lua needs at load
dofile(GAMBITS)
local function registry(first)
    local nextId = first
    return setmetatable({}, { __index = function(self, name)
        if type(name) ~= 'string' then return nil end
        local id = nextId; nextId = nextId + 1; rawset(self, name, id); return id
    end })
end
xi = { module = { registerCommand = function() end }, objType = { PC = 1, TRUST = 2, MOB = 3 },
       animation = { NONE = 0, ATTACK = 1, HEALING = 33 }, settings = { map = { EXP_RATE = 1, SUBJOB_RATIO = 1 }, main = {} } }
setmetatable(xi, { __index = function(t, k) local v = setmetatable({}, { __index = function() return 0 end }) rawset(t, k, v) return v end })
xi.mobMod = { TRUST_DISTANCE = 77 }
xi.recruits = {} -- an unloaded optional component must not return a numeric sentinel for its nested tables
xi.trust = { movementType = { NO_MOVE = -1, NON_COMBAT = -2, MELEE = 0, MID_RANGE = 6, LONG_RANGE = 12 } }
xi.magic = { spellFamily = registry(1), spell = registry(1) }
rawset(xi, 'jobAbility', nil)
dofile(JA_ENUM)
xi.effect = registry(1)
xi.effectFlag = { ERASABLE = 1 }
rawset(xi, 'hardcore', nil)
Module = { new = function() return { addOverride = function() end } end }
package.preload['modules/module_utils'] = function() return true end
for _, m in ipairs({ 'squad_starter_gear', 'squad_rulesets', 'squad_ability_rules', 'squad_ja_jobs_data', 'squad_item_names', 'squad_equipment' }) do
    package.preload['modules/custom/lua/' .. m] = function() return dofile(LUA .. '/' .. m .. '.lua') end
end
package.preload['modules/custom/lua/squad_ventures'] = function() return { homeHooks = {}, away = function() return nil end } end

local W = { squad = {}, unlocks = {}, equip = {}, unlockCalls = {}, spawns = {}, deleted = {} }
GetSquad = function() return W.squad end
GetSquadUnlocks = function() return W.unlocks end
UnlockSquadItem = function(charId, itemId) W.unlockCalls[#W.unlockCalls + 1] = itemId; W.unlocks[itemId] = true end
SetSquadEquip = function(mateId, job, slot, itemId) W.equip[#W.equip + 1] = { mate = mateId, job = job, slot = slot, item = itemId } end
BuildStarterGear = function() return {} end
SaveSquadMate = function() return 1 end
DeleteSquadMate = function(charId, slot) W.deleted[#W.deleted + 1] = slot end
FindSquadItem, GetItemIDByName, GetSquadItemInfo, GetReadOnlyItem = F.FindSquadItem, F.GetItemIDByName, F.GetSquadItemInfo, F.GetReadOnlyItem

__SQUAD_TEST = {}
assert(loadfile(LUA .. '/squad.lua'))()
local H = __SQUAD_TEST.hooks
assert(H and H.commandObj, 'squad.lua without test hooks')
local cmd = H.commandObj
assert(loadfile(LUA .. '/squad_ciphers.lua'))()
local C = SQUAD_CIPHERS
assert(type(C) == 'table' and xi.squad.ciphers == C, 'squad_ciphers.lua did not load beside squad.lua')

-- ---------------------------------------------------------------- a player with bags, and one level 75 Galka Warrior mate
local WAR = 1
local function newPlayer(bag)
    local p = { vars = {}, printed = {}, bag = {}, deleted = {} }
    for _, id in ipairs(bag or {}) do p.bag[id] = (p.bag[id] or 0) + 1 end
    function p:getID() return 4 end
    function p:getName() return 'Testcharone' end
    function p:getObjType() return xi.objType.PC end
    function p:isPC() return true end
    function p:getCharVar(k) return self.vars[k] or 0 end
    function p:setCharVar(k, v) self.vars[k] = v end
    function p:getCharVarsWithPrefix() return {} end
    function p:printToPlayer(text) self.printed[#self.printed + 1] = text end
    function p:getPartyWithTrusts() return {} end
    function p:getZoneID() return 116 end
    function p:getZoneName() return 'East_Ronfaure' end
    function p:getMainLvl() return 75 end
    function p:getGMLevel() return 0 end
    function p:hasStatusEffect() return false end
    function p:checkDistance() return 1 end
    function p:hasItem(id) return (self.bag[id] or 0) > 0 end
    function p:delItem(id, n) self.bag[id] = (self.bag[id] or 0) - (n or 1); self.deleted[#self.deleted + 1] = id; return true end
    function p:delItemAt(id) if (self.bag[id] or 0) < 1 then return false end self.bag[id] = self.bag[id] - 1; self.deleted[#self.deleted + 1] = id; return true end
    function p:timer() end
    function p:getItems(container)
        local out = {}
        if container == 0 then
            for id, n in pairs(self.bag) do if n > 0 then out[#out + 1] = { getID = function() return id end } end end
        end
        return out
    end
    return setmetatable(p, { __index = function() return function() return 0 end end })
end
local function reset(bag, unlocks)
    W.squad = { { id = 7, slot = 1, name = 'Gregor', mjob = WAR, sjob = 0, jobs = { [WAR] = { level = 75, exp = 0 } }, equip = {}, race = 8, face = 0 } }
    W.unlocks, W.equip, W.unlockCalls, W.spawns, W.deleted = {}, {}, {}, {}, {}
    for _, id in ipairs(unlocks or {}) do W.unlocks[id] = true end
    return newPlayer(bag)
end
local function run(p, ...)
    local first = #p.printed + 1
    local ok, err = pcall(cmd.onTrigger, p, ...)
    check(ok, 'command ran: ' .. tostring(err))
    return table.concat(p.printed, '\n', first)
end

-- ================================================================= !squad cipher
section('!squad cipher, through squad.lua\'s own command')
local p = reset({}, { 10112 })                       -- the squad has Zeid's look
local said = run(p, 'cipher')
check(has(said, 'Cipher looks: 1 of 47.') and has(said, 'Galka: Zeid'), '!squad cipher lists the squad\'s looks: ' .. said)
said = run(p, 'cipher', '1')
check(has(said, 'Gregor (Galka): its own look.') and has(said, 'Can wear: Zeid.'), '!squad cipher 1: what fits the mate: ' .. said)
said = run(p, 'cipher', 'Gregor', 'zeid')
check(p.vars.SQUAD_CIPHER_7 == 3010 and has(said, 'Gregor now looks like Zeid. Dismiss and call them again to apply.'), '!squad cipher Gregor zeid: ' .. said)
said = run(p, 'CIPHERS', '1', 'lion')
check(p.vars.SQUAD_CIPHER_7 == 3010 and has(said, 'Gregor cannot look like Lion: not unlocked yet'), 'a locked look is refused: ' .. said)

-- ================================================================= the menu's lines
section('the Squads menu: the sheet\'s Cipher lines and the cap word')
said = run(p, 'sheet', '1')
local cipherAt, endAt = said:find('squadsheet:cipher|3010|Zeid|0', 1, true), said:find('squadsheet:end', 1, true)
check(cipherAt ~= nil and endAt ~= nil and cipherAt < endAt, '!squad sheet 1 has the Cipher line before its end (no engine here: 0)')
check(has(said, 'squadsheet:cipheropt|3010|Zeid') and has(said, 'squadsheet:cipherlock|Iron Eater|reach rank 7 in a nation'), 'and what the mate can wear and can still find')
SquadCipherEngine = function() return 1 end
said = run(p, 'sheet', '1')
check(has(said, 'squadsheet:cipher|3010|Zeid|1'), 'with the engine the line says the server draws it')
said = run(p, 'panel')
local cap2 = said:match('squadpanel:cap2|[^\n]*') or ''
check(has(cap2, ',cipher') and #cap2 <= 150, 'the panel\'s cap2 line offers cipher, and is short enough for the game: ' .. cap2)

-- ================================================================= the call
section('calling the mate: the look reaches the map server')
local function newTrust()
    local t = { locals = {}, renamed = nil }
    function t:setLocalVar(k, v) self.locals[k] = v end
    function t:getLocalVar(k) return self.locals[k] or 0 end
    function t:renameEntity(name) self.renamed = name end
    function t:getPacketName() return self.renamed or 'Trust' end
    function t:getMaster() return nil end
    function t:getObjType() return xi.objType.TRUST end
    function t:isAlive() return true end
    function t:getID() return 17000001 end
    return setmetatable(t, { __index = function() return function() return 0 end end })
end
local trust
SpawnSquadMate = function(player, spec)
    W.spawns[#W.spawns + 1] = spec
    trust = newTrust()
    return trust
end
local function call(p, mate)
    W.spawns = {}
    local ok, err = pcall(xi.squad.callMate, p, mate)
    return ok, err, W.spawns[1]
end
local ok, err, spec = call(p, W.squad[1])
check(ok, 'the call ran: ' .. tostring(err))
check(spec ~= nil and spec.cipher == 3010, 'SpawnSquadMate gets cipher = 3010 (Zeid\'s model): ' .. tostring(spec and spec.cipher))
check(spec ~= nil and spec.race == 8 and spec.id == 7 and spec.mjob == WAR, 'with the mate\'s own race, id and job, as before (its stats are its own)')
check(trust ~= nil and trust.locals.SQUAD_CIPHER == 3010 and trust.locals.SQUAD_ID == 7 and trust.renamed == 'Gregor', 'and the mate is marked (SQUAD_CIPHER) and keeps its name')

run(p, 'cipher', '1', 'off')
ok, err, spec = call(p, W.squad[1])
check(ok and spec ~= nil and spec.cipher == 0 and trust.locals.SQUAD_CIPHER == 0, 'off: cipher = 0, its own look: ' .. tostring(err))

p.vars.SQUAD_CIPHER_7 = 3011                         -- (a look of another race, saved by hand)
ok, err, spec = call(p, W.squad[1])
check(ok and spec ~= nil and spec.cipher == 0, 'a look that does not fit is not handed over: ' .. tostring(err))

p.vars.SQUAD_CIPHER_7 = 3010
SquadCipherEngine = nil
ok, err, spec = call(p, W.squad[1])
check(ok and spec ~= nil and spec.cipher == 0 and p.vars.SQUAD_CIPHER_7 == 3010, 'an older map server: nothing is handed over, and the choice is kept: ' .. tostring(err))
SquadCipherEngine = function() return 1 end

local realSpawnModel = C.spawnModel
C.spawnModel = function() error('broken on purpose') end
ok, err, spec = call(p, W.squad[1])
check(ok and spec ~= nil and spec.cipher == 0, 'if the Cipher file fails, the mate is still called, in its own look: ' .. tostring(err))
C.spawnModel = realSpawnModel
local kept = SQUAD_CIPHERS
SQUAD_CIPHERS = nil
ok, err, spec = call(p, W.squad[1])
check(ok and spec ~= nil and spec.cipher == 0, 'without the Cipher file the mate is called as before: ' .. tostring(err))
said = run(p, 'cipher')
check(has(said, 'Cipher looks are not available'), 'and !squad cipher says so: ' .. said)
SQUAD_CIPHERS = kept

-- ================================================================= giving a Cipher
section('a Cipher given to the squad: !squad give, and traded to a mate')
p = reset({ 10113 })
said = run(p, 'give', '10113')
check(W.unlockCalls[1] == 10113 and p.deleted[1] == 10113 and has(said, 'You give the Cipher: Lion to your squad'), '!squad give 10113: ' .. said)
-- (2026-12-14, Discord krazy) by its name as the game shows it, colon and all
p = reset({ 10113 })
said = run(p, 'give', 'Cipher:', 'Lion')
check(W.unlockCalls[1] == 10113 and p.deleted[1] == 10113 and has(said, 'You give the Cipher: Lion to your squad'), '!squad give Cipher: Lion: ' .. said)
p = reset({ 10113 })
said = run(p, 'give', 'cipher_lion')
check(W.unlockCalls[1] == 10113 and p.deleted[1] == 10113, '!squad give cipher_lion: ' .. said)
-- (this stand-in xi answers 0 for anything it does not know: the squad's juice and medicine files are not loaded here)
rawset(xi.squad, 'juice', false)
rawset(xi.squad, 'meds', false)
p = reset({ 10114 })
local mate = newTrust()
mate.renamed = 'Gregor'
function mate:getMaster() return p end
ok, err = pcall(xi.squad.onTrade, p, mate, { { itemId = 10114, slot = 3, quantity = 1 } })
said = table.concat(p.printed, '\n')
check(ok and W.unlockCalls[1] == 10114 and p.deleted[1] == 10114, 'Cipher: Tenzen traded to a mate: used up, and the squad has the look: ' .. tostring(err))
check(has(said, 'Your squad mates can look like Tenzen now'), 'a Classic look is available to any race: ' .. said)
p = reset({ 10159 })
ok, err = pcall(xi.squad.onTrade, p, mate, { { itemId = 10159, slot = 3, quantity = 1 } })
check(ok and #W.unlockCalls == 0 and p.bag[10159] == 1 and has(table.concat(p.printed, '\n'), 'from after this world\'s era'), 'a later Cipher (Lion II) is refused and kept: ' .. tostring(err))
p = reset({}, { 10113, 12440 })
said = run(p, 'unlocked')
check(has(said, 'Cipher: Lion (look)'), '!squad unlocked names a Cipher row: ' .. said)

-- ================================================================= a deleted mate
section('a deleted mate')
p = reset({}, { 10112 })
p.vars.SQUAD_CIPHER_7 = 3010
said = run(p, 'delete', '1')
check(W.deleted[1] == 1 and p.vars.SQUAD_CIPHER_7 == 0, 'its Cipher look is cleared: ' .. said)

local problems = {}
for _, line in ipairs(LOG) do if has(line, '[ciphers]') or has(line, 'squad_ciphers') then problems[#problems + 1] = line end end
check(#problems == 0, 'nothing about Ciphers in the server log: ' .. table.concat(problems, ' / '))

io.write(string.format('\npassed %d, failed %d\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
