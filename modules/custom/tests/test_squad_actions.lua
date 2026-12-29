-- What the party does and what is done to it (late/zz_squad_actions.lua), with stand-ins for the characters and the files.
--   luajit test_squad_actions.lua <server root> [cost]       (cost: also how long it takes in a big fight, with real files in log/ of the folder it runs in)
local ROOT = assert(arg[1], 'usage: test_squad_actions.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local clock, printed, written, override = 1000, {}, {}, {}
local realOpen, realPrint, realClock = io.open, print, os.clock
package.preload['modules/module_utils'] = function() return true end
GetSystemTime = function() return math.floor(clock) end
os.clock      = function() return clock - 990 end
BotIsBot      = function(id) return id >= 16000000 and id < 16002000 end
super         = function(_, _, damage) return type(damage) == 'number' and damage / 2 or 'as released' end
print         = function(text) printed[#printed + 1] = text end
Module        = { new = function() return { addOverride = function(_, name, f) override[name] = f end } end }
local camp
xi =
{
    magic          = { spell = { FIRE = 144, CURAGA = 7 } },
    weaponskill    = { FAST_BLADE = 32 },
    mobSkill       = { FAST_BLADE_1 = 32, FEATHER_STORM = 617 },
    skillchainType = { FUSION = 10 },
    animation      = { NONE = 0, HEALING = 33 },
    effect         = { POISON = 3, PROTECT = 40, SKILLCHAIN = 799 },
    squad          = { campInfo = function() return camp end },
}
io.open = function(path, mode)
    assert(mode == 'w', 'it only writes')
    return { write = function(_, text) written[#written + 1] = { path = path, text = text } end, close = function() end }
end
dofile(ROOT .. '/modules/custom/late/zz_squad_actions.lua')
local gameIn, chain = override['xi.player.onGameIn'], override['xi.combat.skillchain.calculateSkillchainDamage']

-- (as in the server: what an entity does not have is an error, and a listener takes away every other one with its name)
local E = {}
E.__index = function(_, key) return E[key] or error('not in the stand-in: ' .. tostring(key)) end
function E:getID() return self.id end
function E:getName() return self.name end
function E:isMob() return self.kind == 'mob' end
function E:isAlive() return self.hp > 0 end
function E:isEngaged() return rawget(self, 'target') ~= nil end
function E:getTarget() return rawget(self, 'target') end
function E:getZoneID() return self.zone end
function E:getAllegiance() return self.side end
function E:getNotorietyList() return self.hate end
function E:getPartyWithTrusts() return self.party end
function E:getLocalVar(name) return self.vars[name] or 0 end
function E:setLocalVar(name, value) self.vars[name] = value end
function E:getAnimation() return self.pose end
function E:getMaster() return rawget(self, 'master') end
function E:getXPos() return self.x end
function E:getZPos() return 0 end
function E:getStatusEffects() return self.effects end
function E:getStatusEffect(id) for _, effect in ipairs(self.effects) do if effect.id == id then return effect end end end
function E:addListener(event, name, f)
    assert(not self.running, 'a listener is added while one of the same entity runs')
    for other, list in pairs(self.on) do list[name] = nil; if not next(list) then self.on[other] = nil end end
    self.on[event] = self.on[event] or {}
    self.on[event][name] = f
end
function E:tell(event, ...)
    rawset(self, 'running', true)
    for _, f in pairs(self.on[event] or {}) do f(self, ...) end
    rawset(self, 'running', false)
end

local function who(id, name)
    return setmetatable({ id = id, name = name, kind = 'pc', side = 1, zone = 145, hp = 100, x = 0, pose = 0, hate = {}, vars = {}, effects = {}, on = {}, running = false }, E)
end
local function monster(id, name, on)
    local mob = who(id, name)
    mob.kind, mob.side = 'mob', 0
    if on then rawset(mob, 'target', on); table.insert(on.hate, mob) end
    return mob
end
local function effect(id, icon, seconds, power, tier)
    return { id = id, getEffectType = function() return id end, getIcon = function() return icon end, getEffectFlags = function() return 1 end,
        getDuration = function() return seconds * 1000 end, getTimeRemaining = function() return seconds * 1000 end,
        getPower = function() return power end, getTier = function() return tier end }
end
local function action(results)
    return { getMsg = function(_, id) return results[id] and results[id][1] end, getParam = function(_, id) return results[id] and results[id][2] or 0 end }
end
local function spell(id) return { getID = function() return id end, getSkillType = function() return 36 end, getElement = function() return 1 end } end
local fastBlade = setmetatable({ getID = function() return 32 end }, { __index = function() error('a weapon skill has no such thing') end })
local function mobMove(id, message) return { getID = function() return id end, getMsg = function() return message end } end

local owl, gimli, gandalf
local function party()
    owl, gimli, gandalf = who(1, 'Owl'), who(16002001, 'Gimli'), who(16002002, 'Gandalf')
    gimli.vars.SQUAD_ID, gandalf.vars.SQUAD_ID = 7, 8
    rawset(owl, 'party', { owl, gimli, gandalf })
    assert(gameIn(owl, false, true) == 'as released')
end
-- a second later, with the ticks of the character in it. Gives how often it wrote
local function second()
    written = {}
    for _ = 1, 4 do clock = clock + 0.25; owl:tell('TICK') end
    return #written
end
local function text() return written[#written] and written[#written].text or '' end
local function moves() return text():match('"moves":(%b[])') or '' end
local function pull() return text():match('"pull":(.-),"all"') or '' end
local function has(where, what, label) check(where:find(what, 1, true) ~= nil, label .. ': ' .. where) end

-----------------------------------
party()
check(second() == 1 and written[1].path == 'log/moves_Owl.json', 'in the game: one file with your name')
check(text():match('^{"v":1,"start":1000,"now":%d+,"zone":145,"pull":null,"all":%[.*%],"moves":%[%],"beats":%d+,"ms":%d+}\n$'), 'the file: ' .. text())
has(text(), '{"id":1,"name":"Owl","mob":0,"rest":0,"fx":[]},{"id":16002001,"name":"Gimli","mob":0,"rest":0,"fx":[]}', 'you and the mates')
second()
check(second() == 0, 'nothing happens: nothing is written')

local crow = monster(501, 'Yagudo_"Mendicant"', gimli)
check(second() == 1, 'a monster comes: written')
has(text(), '{"id":501,"name":"Yagudo_Mendicant","mob":1,"rest":0,"target":{"id":16002001,"name":"Gimli"},"fx":[]}', 'the monster, and its name cannot break the file')

gandalf:tell('MAGIC_START', crow, spell(144), {})
clock = clock + 2
gandalf:tell('MAGIC_USE', crow, spell(144), action({ [501] = { 2, 154 } }))
check(second() == 1, 'a spell: written once')
has(moves(), '"who":16002002,"name":"Gandalf","what":"spell","id":144,"called":"FIRE","skill":36,"element":1,"cast":2000,"on":[[501,2,154]]}', 'the spell')

gandalf:tell('MAGIC_USE', gimli, spell(7), action({ [1] = { 367, 60 }, [16002001] = { 7, 75 }, [16002002] = { 367, 61 } }))
second()
check(moves():match('"called":"CURAGA".-"on":%[%[16002001,7,75%],') ~= nil, 'an area cure: its target first')
check(select(2, moves():match('"called":"CURAGA".-"on":(%b[])'):gsub('%[%d', '')) == 3, 'an area cure: each of the three once')

gimli:tell('WEAPONSKILL_USE', crow, fastBlade, 1000, action({ [501] = { 185, 211 } }), 211)
crow.effects = { effect(799, 0, 10, 10, 2) }
check(chain(gimli, crow, 300) == 150, 'the skillchain keeps its damage')
second()
has(moves(), '"what":"ws","id":32,"called":"FAST_BLADE","on":[[501,185,211]]}', 'a weapon skill')
has(moves(), '"what":"chain","id":10,"called":"FUSION","tier":2,"on":[[501,0,150]]}', 'the skillchain')

gimli:tell('ABILITY_USE', crow, { getID = function() return 35 end, getName = function() return 'provoke' end }, action({ [501] = { 100, 0 } }))
crow:tell('WEAPONSKILL_USE', gimli, mobMove(617, 185), 1000, {}, 40)
second()
crow:tell('WEAPONSKILL_USE', gimli, mobMove(617, 185), 1000, {}, 41)
crow:tell('WEAPONSKILL_USE', owl, mobMove(617, 188), 1000, {}, 0)
second()
has(moves(), '"what":"ability","id":35,"called":"provoke","on":[[501,100,0]]}', 'an ability')
has(moves(), '"what":"mob","id":617,"called":"FEATHER_STORM","on":[[16002001,185,40]]}', 'the move of a monster')
has(moves(), '"called":"FEATHER_STORM","on":[[16002001,185,41],[1,188,0]]}', 'its next one, on two of you: one move')
gandalf:tell('WEAPONSKILL_USE', crow, mobMove(32, 185), 1000, {}, 9)
second()
has(moves(), '"what":"mob","id":32,"called":"FAST_BLADE","on"', 'a mate that uses it as monsters do: the name of the weapon skill')
gandalf:tell('ABILITY_USE', nil, {}, {})
check(#printed == 0, 'no target: no error')

gimli.effects = { effect(40, 40, 1800), effect(3, 3, 0), effect(50, 0, 60) }
gimli:tell('EFFECT_GAIN', gimli.effects[1])
second()
check(text():match('{"id":40,"icon":40,"name":"PROTECT","flags":1,"until":(%d+)},{"id":3,"icon":3,"name":"POISON","flags":1,"until":0}%]') ~= nil,
    'effects: only those with an icon, and one without an end: ' .. text())
gimli:tell('EFFECT_LOSE', gimli.effects[1])
second()
table.remove(gimli.effects, 1) -- (the server takes it out of the list a moment after it has told)
second()
has(text(), '"name":"Gimli","mob":0,"rest":0,"fx":[{"id":3,', 'an effect that ends is gone')
second()
check(second() == 0, 'and then quiet again')

gandalf.pose = 33
check(second() == 1, 'a mate sits down to rest: written')
has(text(), '"name":"Gandalf","mob":0,"rest":1,', 'he rests')
has(text(), '"name":"Gimli","mob":0,"rest":0,', 'and this one only stands')
check(second() == 0, 'he goes on resting: quiet')
gandalf.pose = 0
check(second() == 1 and not text():find('"rest":1', 1, true), 'he stands up')

for i = 1, 60 do gimli:tell('ABILITY_USE', crow, { getID = function() return i end, getName = function() return 'x' end }, action({})) end
check(second() == 1 and select(2, moves():gsub('"n":', '')) == 40, 'many moves: the last 40, in one writing')
check(#text() < 8192, 'many moves: the file stays small')

-- whom a monster attacks
local function aim(target)
    rawset(crow, 'target', target)
    second()
    return text():match('"id":501,"name":"[^"]*","mob":1,"rest":0,(.-)"fx"')
end
check(aim(owl) == '"target":{"id":1,"name":"Owl"},', 'it turns to you')
check(second() == 0, 'it goes on with you: quiet')
check(aim(gandalf) == '"target":{"id":16002002,"name":"Gandalf"},', 'and to a mate')
local pet = who(70001, 'Carbuncle')
rawset(pet, 'master', gandalf)
check(aim(pet) == '"target":{"id":70001,"name":"Carbuncle","of":16002002},', 'a pet, and whose it is')
check(aim(who(16000009, 'Kik"iri')) == '"target":{"id":16000009,"name":"Kikiri"},', 'somebody who is not of your party')
rawset(crow, 'target', nil)
rawset(crow, 'isEngaged', function() return true end)
second()
check(text():match('"id":501,.-"rest":0,"fx"') ~= nil, 'it fights, and its target is gone: none')
rawset(crow, 'getTarget', function() error('it must not be asked') end)
rawset(crow, 'isEngaged', nil)
rawset(gimli, 'target', crow)
check(second() == 0 and #printed == 0, 'a mate goes for one that does not fight yet: it is not asked')
rawset(crow, 'getTarget', nil)
rawset(gimli, 'target', nil)
aim(gimli)

-- the puller
camp = { x = 0, y = 0, z = 0, puller = 7, state = 'idle' }
second()
check(pull() == '{"who":16002001,"way":"home"}', 'a mate pulls and is home: ' .. pull())
local far = monster(502, 'Bat')
camp.state, camp.targetEnt, gimli.vars.SQUAD_PULL_PHASE = 'pulling', far, 1
second()
check(pull() == '{"who":16002001,"way":"out","foe":502,"name":"Bat"}', 'he goes: ' .. pull())
rawset(far, 'target', gimli)
second()
check(pull() == '{"who":16002001,"way":"back","foe":502,"name":"Bat"}', 'he comes back with it: ' .. pull())
camp.state = 'fighting'
second()
check(pull() == '{"who":16002001,"way":"home"}', 'he is back: ' .. pull())
camp = { x = 0, y = 0, z = 0, puller = 0, pullerBot = 16002002, state = 'pulling', targetEnt = monster(503, 'Bee') }
second()
check(pull() == '{"who":16002002,"way":"out","foe":503,"name":"Bee"}', 'a mate that is a character: ' .. pull())
camp = { x = 0, y = 0, z = 0, puller = 99, state = 'idle' }
second()
check(pull() == 'null', 'the puller is not here: ' .. pull())
camp, owl.x = { x = 0, y = 0, z = 0, puller = 0, state = 'idle' }, 20
second()
check(pull() == '{"who":1,"way":"home"}', 'you, near the camp: ' .. pull())
owl.x = 30
second()
check(pull() == '{"who":1,"way":"out"}', 'you go out: ' .. pull())
owl.x = 20
rawset(owl, 'target', far)
second()
check(pull() == '{"who":1,"way":"back","foe":502,"name":"Bat"}', 'you come back with it: ' .. pull())
owl.x = 10
second()
check(pull() == '{"who":1,"way":"home"}', 'you are back: ' .. pull())
rawset(owl, 'target', nil)
camp = nil

-- a mate that is called again: the same id, a new one to listen to
local again = who(16002001, 'Gimli')
owl.party[2] = again
second()
again:tell('ABILITY_USE', crow, { getID = function() return 35 end, getName = function() return 'provoke' end }, action({ [501] = { 100, 0 } }))
check(second() == 1, 'a mate that is called again is heard')

local other = monster(900, 'Far_away')
crow.on, other.on = {}, crow.on
other:tell('ABILITY_USE', other, { getID = function() return 1 end, getName = function() return 'x' end }, action({}))
check(second() == 0, 'a monster that is not on you any more: nothing')

gameIn(owl, false, true)
second()
check(moves():find('"called":"provoke"', 1, true) ~= nil, 'another area: the moves before it are kept')

local bot = who(16000005, 'Kikiri')
gameIn(bot, false, true)
check(next(bot.on) == nil, 'the bots of the world report nothing')

E.getNotorietyList = nil
second()
second()
check(#printed == 1 and not printed[1]:find('%%'), 'something is wrong: one line in the log, and no more within a minute')
check(chain(gimli, {}, 300) == 150 and #printed == 1, 'something is wrong at a skillchain: its damage is as released')
E.getNotorietyList = function(self) return self.hate end

io.open, print, os.clock = realOpen, realPrint, realClock
if arg[2] == 'cost' then
    GetSystemTime = function() return math.floor(clock) end
    for _, many in ipairs({ 0, 1, 6, 24 }) do
        party()
        for i = 1, 3 do rawset(owl.party, 3 + i, who(16002002 + i, 'Mate')) end
        for _, member in ipairs(owl.party) do for i = 1, 10 do member.effects[i] = effect(40, 40, 60) end end
        local mobs = {}
        for i = 1, many do mobs[i] = monster(800 + i, 'Yagudo_Mendicant', owl.party[i % 6 + 1]) end
        local looks, began = 2000, os.clock()
        for _ = 1, looks do
            clock = clock + 1
            for i, mob in ipairs(mobs) do
                if i <= 6 then
                    owl.party[i]:tell('MAGIC_USE', mob, spell(144), action({ [800 + i] = { 2, 154 } }))
                    owl.party[i]:tell('EFFECT_GAIN', owl.party[i].effects[1])
                end
            end
            owl:tell('TICK')
        end
        io.write(string.format('%d monsters: %.4f ms for one second of the fight\n', many, (os.clock() - began) * 1000 / looks))
    end
end

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
