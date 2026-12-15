-- (Squadmates V2, 2026-12-13, Discord blitz and Ryenoh) a bot keeps up with the player it follows: custom/v2/pace.lua
--   luajit test_v2_pace.lua <server root>
local ROOT = assert(arg[1], 'usage: test_v2_pace.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

local clock = 1000
os.time = function() return clock end
local OV, WEIGHT = 169, 77
xi = { mod = { MOVE_SPEED_OVERRIDE = OV, MOVE_SPEED_WEIGHT_PENALTY = WEIGHT }, effect = { MOUNTED = 252 }, bots = {} }
local casting = false
xi.bots.isCasting = function() return casting end
local stops = 0
function BotStop() stops = stops + 1 end
local moving = true
function BotIsMoving() return moving end

local function char(id, base)
    local c = { id = id, zone = 100, x = 0, y = 0, z = 0, base = base, mods = {}, flags = {}, bonus = 0 }
    function c:getID() return self.id end
    function c:getZoneID() return self.zone end
    function c:inMogHouse() return self.flags.mog == true end
    function c:isDead() return self.flags.dead == true end
    function c:isEngaged() return self.flags.engaged == true end
    function c:getTarget() return self.mob end
    function c:isInEvent() return self.flags.event == true end
    function c:hasStatusEffect(e) return e == 252 and self.flags.mounted == true end
    function c:getBaseSpeed() return self.base end
    function c:getMod(m) return self.mods[m] or 0 end
    function c:setMod(m, v) self.mods[m] = v end
    function c:getSpeed() -- (CBattleEntity::UpdateSpeed, in the order it asks)
        if self.flags.mounted then return 40 end
        if self.base == 0 then return 0 end
        if self:getMod(OV) > 0 then return self:getMod(OV) end
        return self.base + self.bonus
    end
    function c:checkDistance(o) return math.sqrt((self.x - o.x) ^ 2 + (self.z - o.z) ^ 2) end
    function c:getPos() return { x = self.x, y = self.y, z = self.z, rot = 0 } end
    function c:setPos(x, y, z) self.x, self.y, self.z = x, y, z end
    return c
end

local P = assert(loadfile(ROOT .. '/modules/custom/v2/pace.lua'))()
local you, a, st = char(5, 60), char(16000001, 60), {}
local function turn(far, follows) a.x, a.z = you.x - far, you.z; P.tick(a, st, you, follows ~= false); return a:getMod(OV) end

check(turn(3) == 0, 'close to you, the same pace: nothing is changed')
check(turn(10) == 75, '10 yalms behind: a quarter faster')
check(turn(20) == 96, '20 yalms behind: faster still')
check(turn(28) == 120, '28 yalms behind: twice your pace')
check(turn(3) == 0, 'caught up: its own pace again (its own is not taken from the faster one)')
you.bonus = 40
check(turn(3) == 100, 'your Flee or gear: it has your pace beside you')
you.bonus = -30
check(turn(3) == 0, 'you are slowed: it keeps its own')
check(turn(10) == 75, 'and still catches up from its own pace')
you.bonus = 0
you.base = 120; a.base = 120
turn(3)
check(turn(28) == 240, 'run speed 120')
you.mods[OV] = 200
check(turn(28) == 255, 'never above what the engine can hold')
you.mods[OV], you.base, a.base = 0, 60, 60
turn(3); turn(3)

you.flags.mounted = true
check(turn(3) == 80, 'you ride and it does not: your real pace')
a.flags.mounted = true
check(turn(20) == 0, 'it rides too: riding has its own pace')
you.flags.mounted, a.flags.mounted = nil, nil

local function lets(label, on, off)
    turn(20)
    on()
    check(turn(20) == 0, label)
    off()
end
turn(20); check(turn(20, false) == 0, 'not following (camp, stay, hunt): its own pace')
lets('in its own fight', function() a.flags.engaged = true end, function() a.flags.engaged = nil end)
lets('resting', function() st.resting = true end, function() st.resting = nil end)
lets('on an errand you asked for', function() st.requestUntil = clock + 5 end, function() st.requestUntil = nil end)
lets('bound', function() a.base = 0 end, function() a.base = 60 end)
lets('under Gravity', function() a.mods[WEIGHT] = 50 end, function() a.mods[WEIGHT] = 0 end)
lets('you are in your Mog House', function() you.flags.mog = true end, function() you.flags.mog = nil end)
lets('you have fallen', function() you.flags.dead = true end, function() you.flags.dead = nil end)
lets('another area', function() you.zone = 101 end, function() you.zone = 100 end)
turn(20); P.tick(a, st, nil, false)
check(a:getMod(OV) == 0, 'no player any more')

-- ---------------------------------------------------------------- put behind you
local function wait(far, seconds) for _ = 1, seconds do clock = clock + 1; turn(far) end end
you.x, you.z, st.farSince = 100, 50, nil
turn(40); clock = clock + 2; turn(40)
check(a.x == 60 and stops == 0, '40 yalms for 2 seconds: it runs')
clock = clock + 1; turn(40)
check(a:checkDistance(you) < 4 and a.x < you.x and stops == 1, '3 seconds: put behind you')
check(st.farSince == nil, 'and the count starts over')
turn(40); clock = clock + 2; turn(20); clock = clock + 2; turn(40)
check(a.x == 60, 'it was nearer in between: the count starts over')
local function stays(label, on, off)
    st.farSince = nil
    on(); wait(40, 8)
    check(a.x == 60, label)
    off()
end
stays('not while you fight', function() you.flags.engaged = true end, function() you.flags.engaged = nil end)
stays('not in your cutscene', function() you.flags.event = true end, function() you.flags.event = nil end)
stays('not while it casts', function() casting = true end, function() casting = false end)
stays('not while it rests', function() st.resting = true end, function() st.resting = nil end)
stays('not while you are in the Mog House', function() you.flags.mog = true end, function() you.flags.mog = nil end)
local forgot, spot = 0, nil
xi.navguard = { setPos = function(e, x, y, z, rot, zone, anchor) spot = { zone = zone, anchor = anchor }; e:setPos(x, y, z) end, forget = function() forgot = forgot + 1 end }
st.farSince = nil; wait(40, 4)
check(spot and spot.zone == nil and spot.anchor.x == 100 and forgot == 1, 'placed on the walking map from your spot, in this area; the stuck guard starts over')

-- ---------------------------------------------------------------- you dropped off a ledge (Discord Jaymz)
local clear = false
xi.navguard.segClear = function() return clear end
local function ledge(dy, far) st.farSince, st.stuckSince, st.stuckFrom = nil, nil, nil; you.y = dy; a.y = 0; a.x = you.x - far end
local function seconds(n) for _ = 1, n do clock = clock + 1; P.tick(a, st, you, true) end end
moving = false
ledge(5, 6); seconds(4)
check(a.x == 94 and a.y == 0, 'on the ledge for a few seconds: it waits')
seconds(2)
check(a.y == 5 and a.x > 94, 'still there: put behind you, below the ledge')
a.x, a.y = 94, 0; seconds(10)
check(a.y == 0, 'once per place: it is not fetched again and again')
you.x = 110; seconds(5)
check(a.y == 5, 'you went on: again')
you.x = 100
ledge(5, 6); moving = true
for _ = 1, 10 do a.z = a.z + 3; seconds(1) end
a.z = you.z
check(a.y == 0, 'it is on its way round: left alone')
moving = false
ledge(5, 6); clear = true; seconds(10)
check(a.y == 0, 'a slope (a straight way between you): its place in the line')
clear = false
ledge(1, 12); seconds(10)
check(a.x == 88, 'the same level: its place in the line, also round a corner')
ledge(0, 22); seconds(6)
check(a.x > 94, 'standing still 22 yalms behind: put behind you')

-- (2026-12-14, Discord Quaiton) in a fight too
local mob = char(9, 60)
local function fights(dy, mobY) ledge(dy, 6); you.flags.engaged, a.flags.engaged, a.mob = true, true, mob; mob.x, mob.y = 102, mobY end
ledge(5, 6); you.flags.engaged = true; seconds(6)
check(a.y == 5, 'you fight below and it has not joined: put behind you')
fights(5, 5); seconds(6)
check(a.y == 5, 'it cannot get down to its monster: put behind you')
fights(5, 0); seconds(10)
check(a.y == 0, 'its monster is up there with it: it fights on')
fights(0, 5); seconds(10)
check(a.x == 94, 'on your level, the monster above: left alone')
fights(5, 5); casting = true; seconds(10); casting = false
check(a.y == 0, 'not while it casts')
you.flags.engaged, a.flags.engaged, a.mob = nil, nil, nil
-- at an edge its route starts over again and again: "moving", but on the spot
ledge(5, 6); moving = true; seconds(6); moving = false
check(a.y == 5, 'moving on the spot counts as standing still')
-- the same place again, after a while
a.x, a.y = 94, 0; seconds(10)
check(a.y == 0, 'not again at once')
seconds(12)
check(a.y == 5, 'but again after a while')

-- the real map test (nav_guard.lua): upper floor up to x = 0, the lower one H yalms further down, no map 0.4 yalms from the edge
local NG = assert(loadfile(ROOT .. '/modules/custom/lua/nav_guard.lua'))()
local function floors(height) -- height(x) -> y, or nil where there is no map
    local z = { isNavigablePoint = function(_, p) local y = height(p.x); return y ~= nil and math.abs(p.y - y) <= 1 end }
    function z:findClosestNavPoint(p)
        local best, bd
        for x = p.x - 6, p.x + 6, 0.1 do
            local y = height(x)
            if y then
                local d = (x - p.x) ^ 2 + (y - p.y) ^ 2
                if not bd or d < bd then best, bd = { x = x, y = y, z = p.z }, d end
            end
        end
        return best
    end
    return z
end
for _, H in ipairs({ 2, 3, 4, 5, 8, -3 }) do
    local z = floors(function(x) if math.abs(x) < 0.4 then return nil end return x < 0 and 0 or H end)
    for _, at in ipairs({ { -0.5, 6 }, { -3, 3 }, { -5, 5 }, { -1, 10 } }) do
        check(NG.walkClear(z, { x = at[1], y = 0, z = 0 }, { x = at[2], y = H, z = 0 }) == false, 'a drop of ' .. H .. ' from ' .. at[1] .. ' to ' .. at[2] .. ' is seen')
    end
end
for _, slope in ipairs({ 0.2, 0.5, 1 }) do
    local z = floors(function(x) return x * slope end)
    check(NG.walkClear(z, { x = -5, y = -5 * slope, z = 0 }, { x = 5, y = 5 * slope, z = 0 }) == true, 'a slope of ' .. slope .. ' is a way')
end
local stairs = floors(function(x) return math.floor(x) * 0.5 end)
check(NG.walkClear(stairs, { x = -5, y = -2.5, z = 0 }, { x = 5, y = 2.5, z = 0 }) == true, 'stairs are a way')
local none = { isNavigablePoint = function() return true end, findClosestNavPoint = function() return nil end }
check(NG.walkClear(none, { x = 0, y = 0, z = 0 }, { x = 5, y = 5, z = 0 }) == nil, 'an area without a walking map: cannot be told')

io.write(string.format('test_v2_pace: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
