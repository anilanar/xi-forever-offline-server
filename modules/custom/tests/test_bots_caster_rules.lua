-- (2026-11-30, Discord SprinklesAK "Caster bots stand too far away") the squad mates' placing rules for bots that stay back:
-- xi.bots.casterTurn, run from bots.lua itself with stand-ins for the bot functions.
--   luajit test_bots_caster_rules.lua <server root>
local ROOT = assert(arg[1], 'usage: test_bots_caster_rules.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end

local src = readAll(ROOT .. '/modules/custom/lua/bots.lua')
local a = assert(src:find('xi%.bots%.CASTER = {'))
local b = assert(src:find('\n%-%- %(bots%.cpp registers BotList', a))
xi = { bots = {} }
local clock = 1000
os.time = function() return clock end
local foes, moving, casting = 0, false, false
local moves, stops = {}, 0
BotFoesOn = function() return foes end
BotIsMoving = function() return moving end
BotStop = function() stops = stops + 1; moving = false end
BotCombatMoveTo = function(id, x, y, z) moves[#moves + 1] = { x = x, z = z }; moving = true end
xi.bots.isCasting = function() return casting end
assert((loadstring or load)(src:sub(a, b), '=bots.lua casterTurn'))()

local function entity(id, x, z, job)
    local e = { id = id, p = { x = x, y = 0, z = z }, job = job, alive = true }
    function e:getID() return self.id end
    function e:getPos() return { x = self.p.x, y = self.p.y, z = self.p.z, rot = 0 } end
    function e:isAlive() return self.alive end
    function e:getMainJob() return self.job end
    function e:lookAt() end
    function e:getTarget() return self.tgt end
    return e
end

local function reset() moves, stops, moving, casting, foes = {}, 0, false, false, 0; clock = clock + 100 end
local function dist(m, p) return math.sqrt((m.x - p.x) ^ 2 + (m.z - p.z) ^ 2) end

-- 1. a BLM 3 yalms from the monster goes out to 15, on its own line (it keeps its side)
reset()
local mob = entity(1, 0, 0)
local blm = entity(2, 3, 0, 4)
local st = {}
xi.bots.casterTurn(blm, st, mob, nil)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 15) < 0.01 and moves[1].x > 0 and math.abs(moves[1].z) < 0.01,
    'BLM: walks out to 15 yalms on its own line to the monster')

-- 2. within the tolerance (4 yalms) it stays
reset()
blm.p = { x = 12, y = 0, z = 0 }
xi.bots.casterTurn(blm, st, mob, nil)
check(#moves == 0, 'BLM at 12 (15 - 3): stays (moves only beyond 4 yalms)')

-- 3. a monster on it: it stands still (stops a walk) and does not move
reset()
moving, foes = true, 1
blm.p = { x = 3, y = 0, z = 0 }
xi.bots.casterTurn(blm, st, mob, nil)
check(stops == 1 and #moves == 0, 'a monster attacking it: it stops and does not walk off')

-- 4. at most every 3 s
reset()
blm.p = { x = 2, y = 0, z = 0 }
local st2 = {}
xi.bots.casterTurn(blm, st2, mob, nil)
xi.bots.casterTurn(blm, st2, mob, nil)
check(#moves == 1, 'a second move in the same second waits (every 3 s)')
clock = clock + 3
xi.bots.casterTurn(blm, st2, mob, nil)
check(#moves == 2, '... and comes 3 s later')

-- 5. mid / far: the Bots tab distance
reset()
local st3 = {}
blm.p = { x = 3, y = 0, z = 0 }
xi.bots.casterTurn(blm, st3, mob, 20)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 20) < 0.01, 'far (20): walks out to 20 yalms')

-- 6. RDM: its own squad range (9)
reset()
local rdm = entity(3, 2, 0, 5)
xi.bots.casterTurn(rdm, {}, mob, nil)
check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 9) < 0.01, 'RDM: 9 yalms, the squad range')

-- 7. cramped: walking in and getting nowhere steps the range down 3, to the job's lowest
reset()
local st4 = {}
blm.p = { x = 3, y = 0, z = 0 }
for _ = 1, 5 do
    xi.bots.casterTurn(blm, st4, mob, nil)
    clock = clock + 3
end
check(st4.space.want == 12, 'cramped (no progress 4 times): range down to 12 (was ' .. tostring(st4.space.want) .. ')')
for _ = 1, 30 do
    xi.bots.casterTurn(blm, st4, mob, nil)
    clock = clock + 3
end
check(st4.space.want == 8, 'stuck for long: never below the job floor 8 (' .. tostring(st4.space.want) .. ')')
blm.p = { x = 8, y = 0, z = 0 }
clock = clock + 41
xi.bots.casterTurn(blm, st4, mob, nil)
check(st4.space.want == 11, 'after 40 s it tries 3 yalms more again (' .. tostring(st4.space.want) .. ')')

-- 8. a White Mage in cure reach (17) of the one the monster is on
reset()
local whm = entity(4, 15, 0, 3)
local tank = entity(5, -5, 0, 1)
mob.tgt = tank
local st5 = {}
xi.bots.casterTurn(whm, st5, mob, nil)
check(st5.space.want == 13, 'WHM 20 yalms from the tank: its range comes in 2 (15 -> 13)')
mob.tgt = nil

-- 9. a new monster starts from the full range again
reset()
local mob2 = entity(9, 50, 50)
blm.p = { x = 50, y = 0, z = 53 }
xi.bots.casterTurn(blm, st4, mob2, nil)
check(st4.space.want == 15 and st4.space.foe == 9, 'a new monster: the full range again')

-- 9b. (2026-12-13, Discord tealeah) at a camp: the same distance as anywhere, not its camp spot
reset()
do
    local vars, follows, steps, behind = {}, 0, 0, false
    local whmFar = entity(7, 3, 0, 3)
    function whmFar:getLocalVar(k) return vars[k] or 0 end
    function whmFar:getGambitsEnabled() return true end
    local you = entity(8, 0, 1, 1)
    local far = { standOff = function() return 20 end }
    local camp = { x = 0, y = 0, z = 0, zone = 1 }
    xi.bots.steppingIn = function() return vars.STEP == 1 end
    xi.bots.stepIn = function() steps = steps + 1 end
    xi.bots.behindTankTurn = function(_, _, radius) behind = radius return vars.TANK == 1 end
    BotFollow = function() follows = follows + 1 end
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 20) < 0.01, 'camp, Range far: 20 yalms from the monster')
    reset()
    xi.bots.backTurn(whmFar, {}, you, mob, camp, { standOff = function() return nil end })
    check(#moves == 1 and math.abs(dist(moves[1], mob.p) - 15) < 0.01, 'camp, Range auto: its job\'s 15 yalms')
    reset()
    moving, foes = true, 1
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(stops == 1 and #moves == 0, 'camp, a monster on it: it stands still')
    reset()
    vars.STEP = 1
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(steps == 0 and #moves == 1, 'camp: it does not walk to you for an area spell')
    xi.bots.backTurn(whmFar, {}, you, mob, nil, far)
    check(steps == 1, 'no camp: it does, as before')
    reset()
    vars.STEP, vars.SQUAD_POSITION = 0, 3
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(follows == 1 and #moves == 0, 'camp, position with you: at your side')
    vars.SQUAD_POSITION, vars.TANK = 4, 1
    xi.bots.backTurn(whmFar, {}, you, mob, camp, far)
    check(behind == 20 and #moves == 0, 'camp, position behind the tank: with its own distance')
end

-- 10. a dead bot back from its Home Point waits for the call timer ([Bot]BackAt) before following again
reset()
check(xi.bots.backWaitSec() == 300, 'call timer without squad_config: 5 minutes (' .. tostring(xi.bots.backWaitSec()) .. ')')
local vars = {}
local dead = entity(6, 0, 0, 1)
function dead:getCharVar(k) return vars[k] or 0 end
function dead:setCharVar(k, v) vars[k] = v end
check(xi.bots.backReady(dead), 'never died: follows at once')
vars['[Bot]BackAt'] = clock + 300
check(not xi.bots.backReady(dead), 'just went home: waits')
clock = clock + 299
check(not xi.bots.backReady(dead), '... still waits at 299 s')
clock = clock + 1
check(xi.bots.backReady(dead) and vars['[Bot]BackAt'] == 0, '... follows at 300 s and clears the mark')
vars['[Bot]BackAt'] = clock + 5000
check(xi.bots.backReady(dead), 'a mark too far ahead (clock went back): never stuck')

io.write(string.format('%d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
