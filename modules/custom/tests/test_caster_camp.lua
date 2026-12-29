-- Your squad's casters keep the fight at the squad camp (late/zz_caster_camp.lua), around the real casterTurn and casterSpot of
-- bots.lua, with stand-ins for the bot functions. One turn a second, everybody walks 5 yalms in it.
--   luajit test_caster_camp.lua <server root> [released]       (released: without the file, to see what it is for)
local ROOT     = assert(arg[1], 'usage: test_caster_camp.lua <server root>')
local released = arg[2] == 'released'
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end
local function readAll(p) local f = assert(io.open(p, 'rb')); local s = f:read('*a'); f:close(); return s end
local function far(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end

local clock, W, printed = 1000, nil, {}
os.time = function() return clock end

xi =
{
    bots   = { planned = function() return false end, isCasting = function(bot) return bot.casting == true end },
    effect = { BIND = 11 },
    squad  = { campInfo = function(player) return player.camp end },
    v2     = { member = { cardOf = function(bot) if bot.owner then return bot.id, bot.owner end end } },
}

BotFoesOn = function(id)
    local n = 0
    for _, mob in ipairs(W.mobs) do if mob.alive and mob.target and mob.target.id == id then n = n + 1 end end
    return n
end
BotIsMoving = function(id) return W.who[id].goal ~= nil end
BotStop     = function(id) W.who[id].goal = nil end
BotMoveTo   = function(id, x, y, z)
    if W.refuse then return false end
    W.who[id].goal = { x = x, z = z }
    W.orders = W.orders + 1
    return true
end
BotCombatMoveTo = BotMoveTo
BotFollow       = function() end
GetPlayerByID   = function(id) return W.who[id] end
GetFurthestValidPosition = function(from, distance, theta)
    local p, angle, last = from:getPos(), 2 * math.pi - theta, nil
    last = { x = p.x, y = 0, z = p.z }
    for i = 1, math.floor(distance * 10) do
        local x, z = p.x + math.cos(angle) * i / 10, p.z + math.sin(angle) * i / 10
        if not W.free(x, z) then break end
        last = { x = x, y = 0, z = z }
    end
    return last
end

local src = readAll(ROOT .. '/modules/custom/lua/bots.lua')
local a   = assert(src:find('xi%.bots%.CASTER = {'))
local b   = assert(src:find('\n%-%- %(2026%-12%-17%) who decides where this member stands', a))
assert(loadstring(src:sub(a, b), '=bots.lua casterTurn'))()
if not released then
    print = function(text) printed[#printed + 1] = text end
    dofile(ROOT .. '/modules/custom/late/zz_caster_camp.lua')
end

local E = {}
E.__index = E
function E:getID() return self.id end
function E:getPos() return { x = self.p.x, y = 0, z = self.p.z, rot = 0 } end
function E:isAlive() return self.alive end
function E:isEngaged() return self.target ~= nil end
function E:getTarget() return self.target end
function E:getMainJob() return self.job end
function E:getZoneID() return self.zone end
function E:getHPP() return self.hpp end
function E:getMP() return self.mp end
function E:lookAt() end
function E:getLocalVar(name) return self.vars[name] or 0 end
function E:getCharVar(name) return self.vars[name] or 0 end
function E:getPartyWithTrusts() return W.party end
function E:hasPreventActionEffect() return self.asleep == true end
function E:hasStatusEffect(id) return id == 11 and self.bound == true end
function E:getHitboxSize() return 1 end
function E:playsBySquadRules() return true end
-- what is in the way of the eyes (W.sees, only where a test sets it), as zone:lineOfSight since server v0.5.8
function E:getZone()
    return W.sees and { lineOfSight = function(_, from, to) return W.sees(from, to) end } or nil
end
function E:getNotorietyList()
    local list = {}
    for _, mob in ipairs(W.mobs) do if mob.alive and mob.target then list[#list + 1] = mob end end
    return list
end

local function ent(id, job, x, z)
    local e = setmetatable({ id = id, job = job, p = { x = x, z = z }, alive = true, zone = 123, hpp = 100, mp = 100, vars = {}, st = {} }, E)
    W.who[id] = e
    return e
end

-- you, the tank, at a camp at 0, 0; a monster at mx on you
local function world(mx)
    clock = clock + 1000
    W     = { who = {}, mobs = {}, orders = 0, free = function() return true end }
    W.you = ent(1, 1, 0, 0)
    W.you.vars.SQUAD_PROLE_ME = 1
    W.you.camp = { x = 0, y = 0, z = 0, fight = 20 }
    W.party    = { W.you }
    W.mob      = ent(900, 0, mx or 0, 0)
    W.mob.target, W.mobs[1] = W.you, W.mob
    return W.you, W.mob
end
local function mate(id, job, x, z)
    local e = ent(id, job, x, z)
    e.owner = 1
    W.party[#W.party + 1] = e
    return e
end

local function toward(e, to, size, stop)
    local d = far(e.p, to)
    local s = math.min(size, d - (stop or 0))
    if s > 0 then e.p.x, e.p.z = e.p.x + (to.x - e.p.x) / d * s, e.p.z + (to.z - e.p.z) / d * s end
    return d <= size + (stop or 0)
end

local function run(seconds, each)
    for i = 1, seconds do
        clock = clock + 1
        if each then each(i) end
        for _, e in ipairs(W.party) do
            if e.owner and e.alive then xi.bots.casterTurn(e, e.st, W.mob) end
            if e.goal and not e.casting then if toward(e, e.goal, 5) then e.goal = nil end end
        end
        for _, mob in ipairs(W.mobs) do
            if mob.target and not mob.still and not mob.asleep and not mob.bound then toward(mob, mob.target.p, 5, 3) end
        end
    end
end

-----------------------------------
-- a monster comes for a caster
-----------------------------------
do
    local you, mob = world(1)
    local blm      = mate(2, 4, 15, 0)
    run(3)
    check(far(blm.p, you.p) > 11, 'nothing on it: it stands at its range')
    mob.target = blm
    run(8)
    check(far(blm.p, you.p) <= 2.5 and far(mob.p, you.p) <= 5.5, string.format('a monster on it: it goes to the camp and brings it, %.1f and %.1f yalms from there', far(blm.p, you.p), far(mob.p, you.p)))
    local at = blm:getPos()
    run(20)
    check(far(blm.p, at) < 0.1 and not blm.goal, 'and stands there')
    -- the hate goes to and fro each second
    local walked, last = 0, blm:getPos()
    run(12, function(i)
        mob.target = i % 2 == 0 and blm or you
        walked, last = walked + far(blm.p, last), blm:getPos()
    end)
    check(walked < 0.1, 'the hate goes to and fro: no walking about, yalms: ' .. walked)
    mob.target = you
    run(4)
    check(far(blm.p, at) < 0.1, 'the monster has left it: it stays for a few seconds')
    run(8)
    check(math.abs(far(blm.p, mob.p) - 15) <= 4, 'then to its range again: ' .. far(blm.p, mob.p))
end

do -- the tank stands beside the camp spot, or far away
    local you, mob = world(5)
    local blm      = mate(2, 4, -14, 0)
    you.p          = { x = 5, z = 0 }
    mob.target     = blm
    run(10)
    check(far(blm.p, you.p) <= 2.5, 'the tank is near the camp spot: to the tank')
    you, mob   = world(1)
    blm        = mate(2, 4, -14, 0)
    you.p      = { x = 18, z = 0 }
    mob.target = blm
    run(10)
    check(far(blm.p, you.camp) <= 2.5, 'he is not: to the camp spot')
    -- a mate is the tank
    you, mob   = world(1)
    you.vars.SQUAD_PROLE_ME = 2
    local pld  = mate(3, 7, 0, 4)
    pld.owner, pld.vars.SQUAD_ROLE = nil, 1
    blm        = mate(2, 4, -14, 0)
    mob.target = blm
    run(10)
    check(far(blm.p, pld.p) <= 2.5, 'a mate as the tank')
end

do -- casts
    local you, mob = world(1)
    local whm      = mate(2, 3, 15, 0)
    run(2)
    mob.target, whm.casting = whm, true
    local at = whm:getPos()
    run(4)
    check(far(whm.p, at) < 0.1, 'a cast under way is finished first')
    whm.casting = false
    run(2)
    check(far(whm.p, at) > 4, 'then it walks')
    you, mob = world(1)
    whm      = mate(2, 3, 14, 0)
    run(2)
    at       = whm:getPos()
    mob.target, you.hpp = whm, 25
    run(2)
    check(far(whm.p, at) < 0.1, 'somebody is low: a White Mage stands for the cure')
    you.hpp = 80
    run(1)
    check(far(whm.p, at) > 4, 'cured: it goes')
    you, mob = world(1)
    whm      = mate(2, 3, 14, 0)
    mob.target, you.hpp = whm, 25
    run(8)
    check(far(whm.p, you.p) <= 4, 'no cure comes (its rules, its MP): it does not wait for ever')
    you, mob  = world(1)
    local blm = mate(2, 4, 14, 0)
    mob.target, you.hpp = blm, 25
    run(1)
    check(far(blm.p, { x = 14, z = 0 }) > 4, 'a Black Mage has nothing to wait for')
end

do -- when it cannot
    for _, what in ipairs({ 'asleep', 'bound' }) do
        local _, mob = world(8)
        local blm    = mate(2, 4, 12, 0)
        mob.target, mob[what] = blm, true
        run(8)
        check(far(blm.p, { x = 12, z = 0 }) < 0.1, what .. ': it stands, as released')
    end
    local _, mob = world(8)
    local blm    = mate(2, 4, 14, 0)
    mob.target, W.refuse = blm, true
    run(30)
    check(far(blm.p, { x = 14, z = 0 }) < 0.1, 'no way there: it stands and casts')
    -- one that shoots from where it is
    _, mob     = world(18)
    blm        = mate(2, 4, 14, 0)
    mob.still, mob.target = true, blm
    run(30)
    check(far(blm.p, { x = 0, z = 0 }) <= 2.5 and W.orders <= 4, 'one that does not come: it stands at the camp, orders: ' .. W.orders)
end

-----------------------------------
-- its place in a fight
-----------------------------------
do
    local you, mob = world(10)
    local blm      = mate(2, 4, 12, 0)
    you.p          = { x = 8, z = 0 }
    mob.still      = true
    run(8)
    check(math.abs(far(blm.p, mob.p) - 15) < 1 and far(blm.p, you.camp) < 7, string.format('of the places at its range the one nearest to the camp: %.1f from the camp', far(blm.p, you.camp)))
    -- a small circle, and the way through the camp is blocked
    you, mob       = world(6)
    you.camp.fight = 12
    mob.still      = true
    W.free         = function(x) return x > 0 end
    blm            = mate(2, 4, 8, 0)
    run(8)
    check(far(blm.p, you.camp) <= 12 and far(blm.p, mob.p) >= 8, string.format('not outside the circle when a place inside will do: %.1f from the camp, %.1f from the monster', far(blm.p, you.camp), far(blm.p, mob.p)))
    -- it stands at its range, but outside
    you, mob       = world(16)
    mob.still      = true
    blm            = mate(2, 4, 30, 0)
    run(10)
    check(far(blm.p, you.camp) <= 20, 'it comes in from outside the circle: ' .. far(blm.p, you.camp))
    W.orders = 0
    run(60)
    check(W.orders == 0, 'and then stands, orders: ' .. W.orders)
    -- nothing inside: as near as it gets, and no walking about
    you, mob       = world(18)
    mob.still      = true
    you.camp.fight = 5
    W.free         = function(x) return x > 17 end
    blm            = mate(2, 4, 20, 0)
    run(10)
    W.orders = 0
    run(60)
    check(far(blm.p, mob.p) >= 8 and W.orders == 0, 'no place inside: outside, and it stands, orders: ' .. W.orders)
end

do -- a pillar between the caster and the monster (the server's casterSpot looks for a clear place since v0.5.8)
    -- is the pillar, a circle at x, z, on the line between the two?
    local function pillar(x, z, size)
        return function(from, to)
            local dx, dz = to.x - from.x, to.z - from.z
            local along  = math.max(0, math.min(1, ((x - from.x) * dx + (z - from.z) * dz) / math.max(0.01, dx * dx + dz * dz)))
            return far({ x = from.x + dx * along, z = from.z + dz * along }, { x = x, z = z }) > size
        end
    end

    -- at a camp
    local you, mob = world(10)
    mob.still      = true
    W.sees         = pillar(2, 0, 2)
    local blm      = mate(2, 4, -5, 0)
    run(12)
    check(W.sees(blm.p, mob.p) and far(blm.p, you.camp) <= 20, string.format('at a camp: from behind a pillar to a place that sees the monster, %.1f yalms from the camp', far(blm.p, you.camp)))
    check(W.orders == 1, 'in one walk, orders: ' .. W.orders)
    W.orders = 0
    run(60)
    check(W.orders == 0, 'and there it stands, orders: ' .. W.orders)
    -- without a camp, where this file must not be in the way
    you, mob  = world(10)
    you.camp  = nil
    mob.still = true
    W.sees    = pillar(2, 0, 2)
    blm       = mate(2, 4, -5, 0)
    run(12)
    check(W.sees(blm.p, mob.p) and W.orders == 1, 'without a camp too, in one walk, orders: ' .. W.orders)
    -- the only places inside the circle do not see it: outside, and no walking to and fro
    you, mob       = world(16)
    mob.still      = true
    W.sees         = function(from) return from.x > 21 end
    blm            = mate(2, 4, 30, 0)
    run(12)
    check(W.sees(blm.p, mob.p), 'it does not come in to a place without sight')
    W.orders = 0
    run(60)
    check(W.orders == 0, 'and stands, orders: ' .. W.orders)
    -- nowhere to see it from: it stays where it is
    you, mob  = world(10)
    mob.still = true
    W.sees    = function() return false end
    blm       = mate(2, 4, -5, 0)
    run(30)
    check(blm.p.x == -5 and W.orders == 0, 'no place sees it: it stays, as released')
end

do -- the one the monster is on is out of the White Mage's cure reach (casterSpot's last argument since server v0.5.10)
    -- the tank, 14 yalms behind the monster: from the far side of it the White Mage is 29 yalms away
    for _, camp in ipairs({ true, false }) do
        local how      = camp and 'at a camp' or 'without a camp'
        local you, mob = world(0)
        mob.still      = true
        you.p          = { x = 14, z = 0 }
        you.camp       = camp and { x = -14, y = 0, z = 0, fight = 20 } or nil
        local whm      = mate(2, 3, -15, 0)
        run(12)
        check(far(whm.p, you.p) <= 17 and far(whm.p, mob.p) >= 8, string.format('%s: to a place where its cures reach, %.1f yalms from him, %.1f from the monster', how, far(whm.p, you.p), far(whm.p, mob.p)))
        W.orders = 0
        run(60)
        check(W.orders == 0, how .. ': and there it stands, orders: ' .. W.orders)
    end
    -- at its range and in reach, but outside the circle: it does not come in to a place out of reach
    local you, mob = world(0)
    mob.still      = true
    you.p          = { x = 9, z = 0 }
    you.camp       = { x = -20, y = 0, z = 0, fight = 13 }
    local whm      = mate(2, 3, 2, 15)
    run(12)
    check(far(whm.p, you.p) <= 17, string.format('not into the circle when its cures do not reach from there: %.1f yalms from him', far(whm.p, you.p)))
    W.orders = 0
    run(60)
    check(W.orders == 0, 'no walking to and fro, orders: ' .. W.orders)
    -- a Black Mage has no cures: into the circle
    you, mob  = world(0)
    mob.still = true
    you.p     = { x = 9, z = 0 }
    you.camp  = { x = -20, y = 0, z = 0, fight = 13 }
    local blm = mate(2, 4, 2, 15)
    run(12)
    check(far(blm.p, you.camp) <= 13, string.format('a Black Mage does come in: %.1f yalms from the camp', far(blm.p, you.camp)))
end

do -- the fight does not wander off: the hate goes round for ten minutes
    math.randomseed(3)
    local most, sum, n = 0, 0, 0
    local you, mob     = world(2)
    for i = 2, 4 do mate(i, ({ 4, 3, 5 })[i - 1], 10, i * 3 - 9) end
    you.vars.SQUAD_PROLE_ME = 0
    run(600, function()
        if math.random(8) == 1 then mob.target = W.party[math.random(4)] end
        toward(you, mob.p, 5, 2)
        most, sum, n = math.max(most, far(mob.p, you.camp)), sum + far(mob.p, you.camp), n + 1
    end)
    check(most <= 20 and sum / n < 8, string.format('ten minutes of hate going round: the monster %.1f yalms from the camp on average, %.1f at most', sum / n, most))
end

-----------------------------------
-- where nothing changes
-----------------------------------
for _, who in ipairs({ 'no camp', 'an invited bot', 'plans', 'on a pull', 'another area' }) do
    local you, mob = world(1)
    local blm      = mate(2, 4, 15, 0)
    if who == 'no camp' then you.camp = nil
    elseif who == 'an invited bot' then blm.owner = nil
    elseif who == 'on a pull' then you.camp.state, you.camp.pullerBot = 'pulling', 2
    elseif who == 'another area' then blm.zone = 124 end
    mob.target = blm
    for _ = 1, 8 do
        clock = clock + 1
        xi.bots.casterTurn(blm, blm.st, mob, nil, nil, who == 'plans' and function() return true end or nil)
    end
    check(W.orders == 0 and blm.p.x == 15, who .. ': it stands where it is, as released')
end

if not released then -- an error in the file, and a second load
    local _, mob = world(1)
    local blm    = mate(2, 4, 15, 0)
    mob.target   = blm
    local camp   = xi.squad.campInfo
    xi.squad.campInfo = function() error('100% broken') end
    run(5)
    check(blm.p.x == 15 and #printed == 1 and not printed[1]:find('%%') and printed[1]:find('100 broken'), 'an error: as released, one line in the log')
    xi.squad.campInfo = camp
    dofile(ROOT .. '/modules/custom/late/zz_caster_camp.lua')
    run(8)
    check(far(blm.p, { x = 0, z = 0 }) <= 2.5, 'loaded a second time')
end

io.write(string.format('test_caster_camp: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
