-- Auto-play (late/zz_autoplay.lua) in a small stand-in world, with the real path finder on drawn maps:
--   luajit test_autoplay.lua <server root> [<folder with the .nav files>]        (with it, also at a real zone line)
-- The stand-in client does what the real one did (measured in issue 241): it runs straight to the told place, in each tick a
-- quarter of the way and 2 yalms at most, and turns when told. Zone ticks are 0.4 seconds. No server, no database.
local root = arg and arg[1] or '.'
local real = arg and arg[2]
local passed, failed = 0, 0
local log, realPrint = {}, print
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; realPrint('FAIL: ' .. label) end
end

local ffi  = require('ffi')
local F    = dofile(root .. '/modules/custom/tests/autoplay_map_fixture.lua')
local file = os.tmpname()
local clock, wall = 100, 1790000000
os.clock = function() return clock end
GetSystemTime = function() return wall + math.floor(clock) end

local function quiet(...) log[#log + 1] = table.concat({ ... }, ' ') end

package.preload['modules/module_utils'] = function() return true end
package.preload['modules/custom/lua/autoplay_nav'] = function()
    local Nav  = dofile(root .. '/modules/custom/lua/autoplay_nav.lua')
    local open = Nav.open
    Nav.open   = function(path)
        if path == 'navmeshes/Field.nav' then return open(file) end
        for _, name in ipairs({ '/Yuhtunga_Jungle.nav', '/Crawlers_Nest.nav' }) do
            if real and path == 'navmeshes' .. name then return open(real .. name) end
        end
        return nil, 'none'
    end
    return Nav
end
package.preload['modules/custom/lua/autoplay_packets'] = function() return dofile(root .. '/modules/custom/lua/autoplay_packets.lua') end

-- what a monster would notice (bots_senses.lua needs the server's data): here every one with .aggro, within 15 yalms
package.preload['modules/custom/lua/bots_senses'] = function()
    return { aggroesOn = function(mob) return mob.aggro == true end, info = function(mob) return mob end, noticeRange = function() return 15 end }
end

local EXITS = dofile(root .. '/modules/custom/lua/autoplay_exits.lua') -- (zone 100 is the drawn one, W.exits)
package.preload['modules/custom/lua/autoplay_exits'] = function() return EXITS end

local overrides, commands = {}, {}
local function override(_, name, func)
    setfenv(func, setmetatable({ super = function() return name:find('Ability') and 0 or 'super' end }, { __index = _G }))
    overrides[name] = func
end
Module = { new = function() return { addOverride = override } end }
xi =
{
    module     = { registerCommand = function(name, c) commands[name] = c.onTrigger end },
    msg        = { channel = { SYSTEM_3 = 29 }, basic = { TOO_FAR_AWAY = 78 } },
    action     = { category = { MAGIC_CASTING = 30, RANGED_START = 12, ITEM_USING = 28, WEAPONSKILL_FINISH = 3, JOBABILITY_FINISH = 6, MOBABILITY_USING = 34 } },
    objType    = { PC = 1, MOB = 4 },
    allegiance = { MOB = 0 },
    slot       = { LINK1 = 16 },
    zoneMisc   = { TREASURE = 0x100 },
    effectFlag = { INVISIBLE = 0x400 },
    effect     = { TERROR = 28, SNEAK = 71, COLURE_ACTIVE = 612, TRICK_ATTACK = 87, WIDENED_COMPASS = 508, HEALING = 33, BIND = 11, MOUNTED = 252, LEAVEGAME = 74, WEAKNESS = 1 },
    animation  = { DEATH = 3 },
    job        = { WAR = 1, WHM = 3, BLM = 4, RDM = 5, PLD = 7, DRK = 8, SMN = 15, BLU = 16, SCH = 20, GEO = 21, RUN = 22 },
    squad      = {},
    settings   = { main = { RESTRICT_CONTENT = 1, ENABLE_ROTZ = 1, ENABLE_TOAU = 1, ENABLE_WOTG = 0, ENABLE_ABYSSEA = 0 }, map = { HEALING_TICK_DELAY = 10 } },
}

local function far(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end
local function look(a, b) return math.floor(-math.atan2(b.z - a.z, b.x - a.x) * 128 / math.pi + 0.5) % 256 end

-----------------------------------
-- the world
-----------------------------------
local W
local E = {}
E.__index = E
function E:getID() return self.id end
function E:getTargID() return self.id % 4096 end
function E:getName() return self.name end
function E:getObjType() return self.type end
function E:getZoneID() return self.zone end
function E:getZone() return { getName = function() return W.zoneName end, getMobs = function() return W.mobs end } end
function E:getPos() return { x = self.p.x, y = self.p.y, z = self.p.z, rot = self.p.rot } end
function E:isSpawned() return not self.gone end
function E:isAlive() return self.hp > 0 end
function E:isDead() return self.hp <= 0 or self.zoning == true or self.rising == true end
function E:getHPP() return self.hp end
function E:getHP() return self.hp end
function E:getMP() return self.mp or 0 end
function E:getMaxMP() return self.mp and 100 or 0 end
function E:getMPP() return self.mp or 0 end
function E:getMainJob() return self.job or 1 end
function E:isNM() return self.nm == true end
function E:getAllegiance() return self.type == 4 and 0 or 1 end
function E:getMainLvl() return self.level or 10 end
function E:getUntargetable() return self.under == true end
function E:isEngaged() return self.target ~= nil end
function E:getTarget() return self.target end
function E:hasClaim(mob) return mob.claimed == true end
function E:getEntity(targid)
    for _, mob in ipairs(W.mobs) do if mob:getTargID() == targid then return mob end end
end
function E:getPartyWithTrusts() return W.party end
function E:getNotorietyList()
    local list = {}
    for _, mob in ipairs(W.mobs) do if mob.target == self and mob.hp > 0 then list[#list + 1] = mob end end
    return list
end
function E:checkDistance(other) return far(self.p, other.p) end
function E:getMeleeRange() return 3.4 end
function E:getHitboxSize() return 0.7 end
function E:engage(targid)
    local mob = self:getEntity(targid)
    if mob and mob.hp > 0 and far(self.p, mob.p) < 30 then self.target = mob; W.changed = true end
end
function E:disengage() self.target = nil; W.changed = true end
function E:getCharVar(name) return W.vars[name] or 0 end
function E:setCharVar(name, value) W.vars[name] = value end
function E:getLocalVar(name) return self.vars and self.vars[name] or W.locals[name] or 0 end
function E:printToPlayer(text)
    assert(not text:find('%%'), 'a percent sign')
    W.said[#W.said + 1] = text
end
function E:addListener(event, name, func) assert(event == 'TICK' and name == 'AUTOPLAY'); self.listener = func end
function E:removeListener(name) assert(name == 'AUTOPLAY'); self.listener = nil end
function E:getCurrentAction() if self.type == 4 then return self.casting and 30 or 1 end return W.casting and 30 or W.acting or 1 end
function E:hasPreventActionEffect() if self.type == 4 then return self.asleep == true end return W.asleep == true end
function E:hasStatusEffect(id) if self.type == 4 then return id == 11 and self.bound == true end return W.effects[id] == true end
function E:delStatusEffect(id)
    if id == 33 and W.effects[33] then W.stood = clock end
    W.effects[id], W.changed = nil, true
end
function E:addStatusEffect(id, how)
    assert(id == 33 and how.power == 0 and how.duration == 0 and how.tick == 10 and how.origin == self, 'not as /heal does it')
    assert(self.hp > 0 and not self.target and not W.casting and not W.effects[33], 'it cannot sit down now')
    W.effects[33], W.changed, W.sat, W.sits = true, true, clock, W.sits + 1
end
function E:hasStatusEffectByFlag() return false end
function E:getStatusEffect() return nil end
function E:getStatusEffects() return {} end
function E:isInEvent() return false end
function E:isCharmed() return W.charmed == true end
function E:inMogHouse() return false end
function E:getSpeed() return W.speed end
function E:getBaseSpeed() return 50 end
function E:getEquippedItem() return nil end
function E:getPet() return self.pet end
function E:isSeekingParty() return false end
function E:canUseMisc() return true end
function E:getGender() return 0 end
function E:getSize() return 1 end
function E:getVisibleGMLevel() return 0 end
function E:getWallhack() return false end
function E:getAnimation() return (self.hp <= 0 or self.rising) and 3 or self.type == 1 and W.effects[33] and 33 or self.target and 1 or 0 end
function E:getNewPlayer() return false end
function E:getMentor() return false end
function E:getCostume() return 0 end
function E:sendDebugPacket(b) W.queue[#W.queue + 1] = b end
GetPlayerByID = function(id) return id == 2 and W.player or nil end
SendLuaFuncStringToZone = function(from, to, text) assert(from == to); W.echo[#W.echo + 1] = text end

local function ent(kind, id, name, x, z)
    return setmetatable({ type = kind, id = id, name = name, zone = 100, hp = 100, p = { x = x, y = 0, z = z, rot = 0 } }, E)
end

local four = ffi.new('union { float value; uint8_t bytes[4]; }')
local function float(b, at)
    for i = 0, 3 do four.bytes[i] = b[at + 1 + i] end
    return four.value
end

local function world(rows, x, z)
    F.write(file, rows)
    local spot = F.at(x, z)
    W =
    {
        zoneName = 'Field', mobs = {}, vars = { GAMBITS_ON = 1 }, locals = {}, said = {}, queue = {}, echo = {}, effects = {}, speed = 50,
        off = 0, ons = 0, course = {}, drops = 0, sits = 0,
    }
    W.player = ent(1, 2, 'Xctltest', spot.x, spot.z)
    W.party  = { W.player }
    return W.player
end

local function monster(col, row, name)
    local spot = F.at(col, row)
    local mob  = ent(4, 17186816 + 10 + #W.mobs, name or 'Wild_Rabbit', spot.x, spot.z)
    W.mobs[#W.mobs + 1] = mob
    return mob
end

local function toward(e, to, size, stop)
    local d = far(e.p, to)
    local s = math.min(size, math.max(0, d - (stop or 0)))
    if s > 0 then e.p.x, e.p.z = e.p.x + (to.x - e.p.x) / d * s, e.p.z + (to.z - e.p.z) / d * s end
    return s
end

-- is this place in the area where the client leaves the zone? { name, x, y, z, turn, size x, size y, size z }
local function inExit(p)
    for _, e in ipairs(EXITS[W.player.zone] or {}) do
        local dx, dz, c, s = p.x - e[2], p.z - e[4], math.cos(e[5]), math.sin(e[5])
        if math.abs(dx * c - dz * s) <= e[6] / 2 and math.abs(dx * s + dz * c) <= e[8] / 2 and math.abs(p.y - e[3]) <= e[7] / 2 then return true end
    end
    return false
end

-- one tick of the zone, then the client
local function tick()
    clock = clock + 0.4
    local player = W.player
    if W.each then W.each() end
    for _, mob in ipairs(W.mobs) do
        if mob.target and mob.hp > 0 and mob.chases ~= false and toward(mob, mob.target.p, 2, 2) == 0 and mob.target == player then W.changed = true end
        if mob.steady and mob.target and mob.hp > 0 then -- (as mob_controller.cpp: it comes to 3 yalms, and turns to its target in reach)
            if far(mob.p, mob.target.p) > 3.4 then toward(mob, mob.target.p, 2, 3) end
            if not mob.stiff and far(mob.p, mob.target.p) > 0.01 then mob.p.rot = look(mob.p, mob.target.p) end
        end
    end

    if player.listener then player.listener(player) end
    if W.changed then W.queue[#W.queue + 1] = 'server'; W.changed = false end -- (PostTick: its own status, without the mode)
    for _, text in ipairs(W.echo) do if not W.noEcho then assert(loadstring(text))() end end
    W.echo = {}

    -- resting: from the second time on it gives something; a blow ends it
    if W.effects[33] and player.type == 1 then
        assert(player.hp > 0, 'a dead one sits')
        if W.hurt then W.effects[33], W.stood = nil, clock
        elseif not W.sick and clock - W.sat >= 20 then
            W.sat = W.sat + 10
            player.hp, player.mp, W.changed = math.min(100, player.hp + 12), player.mp and math.min(100, player.mp + 14), true
        end
    end

    local before, seat = W.mode, W.effects[33] and { x = player.p.x, z = player.p.z }
    for _, b in ipairs(W.queue) do
        if b == 'server' then W.mode = false
        elseif b[1] == 0x37 then W.mode = b[0x30] >= 0x40
        elseif b[1] == 0x0D then W.course[#W.course + 1] = { x = float(b, 0x0C), z = float(b, 0x14), rot = b[0x0C] } end
    end
    W.queue = {}
    if before and not W.mode then W.drops = W.drops + 1 end

    -- a tick behind
    local told = W.course[#W.course - 1]
    if W.mode and told and not W.deaf then
        local was = player:getPos()
        toward(player, told, math.min(2, 0.27 * far(player.p, told)))
        for i = 0, 10 do
            local p = { x = was.x + (player.p.x - was.x) * i / 10, y = 0, z = was.z + (player.p.z - was.z) * i / 10 }
            if inExit(p) then W.zoned = W.zoned or string.format('%.1f %.1f', p.x, p.z) end
        end
        player.p.rot = told.rot
        if W.walls then assert(W.walls(player.p), string.format('it ran into a wall at %.1f %.1f', player.p.x, player.p.z)) end
    end

    if seat then assert(far(seat, player.p) < 0.3, 'it slides over the ground while it sits') end

    -- blows
    local mob = player.target
    if mob then
        local off = (player.p.rot - look(player.p, mob.p)) % 256
        if far(player.p, mob.p) <= 3.4 and (off < 32 or off > 224) then
            mob.hits, mob.claimed = (mob.hits or 0) + 1, true
            if not mob.sticky then mob.target = mob.target or player end
            if not mob.tough then mob.hp = mob.hp - 10 end
            if mob.hp <= 0 then mob.target, player.target, W.changed = nil, nil, true end
        end
    end
end

local function run(ticks, done)
    for i = 1, ticks do
        tick()
        if done and done() then return i end
    end
    return nil
end

local function send(word, line) commands[word](W.player, line) end
local function saw(text)
    for _, line in ipairs(W.said) do if line:find(text, 1, true) then return true end end
    return false
end

print = quiet
dofile(root .. '/modules/custom/late/zz_autoplay.lua')
print = realPrint
local drives = xi.autoplay.drives
print = quiet

local OPEN = { '..........', '..........', '..........', '..........', '..........', '..........', '..........', '..........' }

-----------------------------------
-- who may use it
-----------------------------------
do
    local other = world(OPEN, 4, 4)
    other.id, other.name = 3, 'Stranger'
    for _, line in ipairs({ 'on', 'off', 'toggle', '', 'range 10' }) do send('autoplay', line) end
    send('letgo')
    check(#W.said == 6 and saw('Not switched on for this character') and not drives[3] and not other.listener and not W.vars.AUTOPLAY_RANGE, 'a stranger is refused, every command')
    for _, wrong in ipairs({ { 1, 'Xctltest' }, { 2, 'Owl' }, { 3, 'Owl' }, { 1, 'owl' } }) do
        other.id, other.name = wrong[1], wrong[2]
        send('autoplay', 'on')
        check(not next(drives), string.format('refused: id %d as %s', wrong[1], wrong[2]))
    end

    -- Owl may (Anil, 2026-12-22): the whole way, on and off
    other.id, other.name = 1, 'Owl'
    GetPlayerByID = function(id) return id == 1 and W.player or nil end
    local mob = monster(5, 4)
    send('autoplay', 'on')
    check(drives[1] and not drives[2] and other.listener, 'Owl may use it')
    check(run(40, function() return mob.hp <= 0 end) and W.drops == 0, 'and is played')
    send('letgo')
    check(run(15, function() return not next(drives) end) and not other.listener and W.mode == false, 'and has the keys back')
    GetPlayerByID = function(id) return id == 2 and W.player or nil end
end

-----------------------------------
-- settings, starting where it cannot
-----------------------------------
do
    world(OPEN, 4, 4)
    send('autoplay', 'levels 3 8'); send('autoplay', 'range 30'); send('autoplay', 'minutes 1')
    check(W.vars.AUTOPLAY_LOW == 3 and W.vars.AUTOPLAY_HIGH == 8 and W.vars.AUTOPLAY_RANGE == 30 and saw('Range 30, levels 3 to 8, 1 minutes'), 'settings')
    for _, line in ipairs({ 'levels 8 3', 'range 999', 'range', 'minutes', 'minutes 601', 'minutes x', 'dance' }) do send('autoplay', line) end
    check(W.vars.AUTOPLAY_LOW == 3 and W.vars.AUTOPLAY_RANGE == 30 and W.vars.AUTOPLAY_MINUTES == 1 and saw('minutes 0-600'), 'wrong settings change nothing')
    send('autoplay', 'levels off')
    check(saw('levels 1 to 10'), 'levels off')
    for _, word in ipairs({ 'off', '0' }) do
        W.vars.AUTOPLAY_MINUTES, W.said = 5, {}
        send('autoplay', 'minutes ' .. word)
        check(W.vars.AUTOPLAY_MINUTES == 0 and saw('no time limit'), 'minutes ' .. word)
    end
    W.zoneName = 'Nowhere'
    send('autoplay', 'on')
    check(not drives[2] and saw('no walking map'), 'no map, no start')
    W.zoneName, W.charmed = 'Field', true
    send('autoplay', 'on')
    check(not drives[2] and saw('Not now'), 'not while charmed')
    send('letgo')
    check(saw('off already'), 'letgo when it is off')
end

-----------------------------------
-- the whole round: pull, fight, back to camp
-----------------------------------
do
    local player = world(OPEN, 3, 4)
    local camp   = player:getPos()
    local mob    = monster(5, 4)
    monster(6, 4, 'Notorious').nm = true
    monster(9, 8)
    send('autoplay', 'on')
    check(drives[2] and saw('On until you end it') and not saw('minutes'), 'on, without a time limit')
    run(4)
    check(W.mode == true, 'the client is told that the server moves it')
    check(run(40, function() return mob.hp <= 0 end), 'it goes to the monster and kills it')
    check(run(30, function() return far(player.p, camp) < 0.4 end), 'and is back at the camp')
    run(10)
    check(player.p.rot == camp.rot and not player:isEngaged(), 'it looks as it did, with its weapon away')
    check(W.mobs[2].hp == 100 and W.mobs[3].hp == 100, 'the notorious one and one too far away are left alone')
    check(W.drops == 0, 'the mode never dropped: ' .. W.drops)
    local x = player.p.x
    send('letgo')
    check(run(8, function() return not drives[2] end) and W.mode == false and not player.listener and saw('You have your keys back'), 'letgo')
    check(math.abs(player.p.x - x) < 0.01, 'no jump')
end

-- without the second message the mode drops, so the check above means something
do
    world(OPEN, 3, 4)
    local mob = monster(5, 4)
    W.noEcho = true
    send('autoplay', 'on')
    run(40, function() return mob.hp <= 0 end)
    run(3)
    check(W.drops > 0, 'without the second message the mode drops: ' .. W.drops)
    send('letgo'); run(15)
end

-----------------------------------
-- around a wall, and never into it
-----------------------------------
local WALL = {
    '..........',
    '....##....',
    '....##....',
    '....##....',
    '....##....',
    '....##....',
    '..........',
    '..........' }
local function free(p)
    local col, row = math.floor(p.x / 8) + 1, math.floor(-p.z / 8) + 1
    return WALL[row] and WALL[row]:sub(col, col) == '.'
end
do
    local player = world(WALL, 3, 4)
    W.vars.AUTOPLAY_RANGE = 40
    W.walls   = free
    local mob = monster(8, 4)
    local z0  = player.p.z
    send('autoplay', 'on')
    local out = 0
    local n   = run(120, function() out = math.max(out, math.abs(player.p.z - z0)) return (mob.hits or 0) > 0 end)
    check(n and out > 15, 'it runs around the wall to the monster, in ticks: ' .. tostring(n))
    check(run(100, function() return mob.hp <= 0 end) and run(120, function() return far(player.p, drives[2].camp) < 0.4 end), 'and back around it')
    send('letgo'); run(15)
end

-----------------------------------
-- the main case: the monster leaves him for a mate behind the wall, and he runs after it at once
-----------------------------------
do
    local player = world(WALL, 3, 4)
    W.walls   = free
    W.vars.AUTOPLAY_RANGE = 40
    local spot = F.at(8, 4)
    local mate = ent(1, 16002000, 'Mate', spot.x, spot.z)
    W.party[2] = mate
    local mob  = monster(3, 5)
    mob.tough  = true
    send('autoplay', 'on')
    check(run(30, function() return (mob.hits or 0) > 3 end), 'it fights')
    -- lost hate: the monster is at the mate now
    mob.target, mob.sticky, mob.hits = mate, true, 0
    mob.p = { x = spot.x - 2, y = 0, z = spot.z, rot = 0 }
    local stood = player:getPos()
    run(4)
    check(far(player.p, stood) > 1, 'it runs within two seconds')
    check(player.target == mob, 'still on the same monster')
    local n = run(80, function() return mob.hits > 0 end)
    check(n, 'it runs around the wall after it and hits it again, in ticks: ' .. tostring(n))
    send('letgo'); run(15)
end

-----------------------------------
-- a monster that keeps moving, two attackers
-----------------------------------
do
    local player = world(OPEN, 3, 4)
    W.vars.AUTOPLAY_RANGE = 30
    local mob    = monster(5, 4)
    mob.tough, mob.chases = true, false
    local a = 0
    W.each = function()
        a = a + 0.05
        local spot = F.at(5, 4)
        mob.p = { x = spot.x + math.cos(a) * 10, y = 0, z = spot.z + math.sin(a) * 10, rot = 0 }
    end
    send('autoplay', 'on')
    run(30)
    mob.hits = 0
    run(50)
    check(mob.hits > 25, 'it stays on a monster that walks around, hits in 50 ticks: ' .. mob.hits)
    send('letgo'); run(15)

    -- (seen in the game: the rabbit came to rest right behind him, and he never saw it)
    player = world(OPEN, 3, 4)
    mob    = monster(5, 4)
    mob.tough, mob.chases = true, false
    send('autoplay', 'on')
    run(30, function() return (mob.hits or 0) > 0 end)
    run(40)
    local turn = player.p.rot * math.pi / 128
    mob.p = { x = player.p.x - math.cos(turn) * 0.17, y = 0, z = player.p.z + math.sin(turn) * 0.17, rot = 0 }
    drives[2].target.at = nil -- (it came slowly)
    mob.hits = 0
    run(20)
    check(mob.hits > 8 and far(player.p, mob.p) > 0.6, 'it hits a monster that stands in it: ' .. mob.hits)
    mob.p, mob.hits = { x = player.p.x, y = 0, z = player.p.z, rot = 0 }, 0
    drives[2].target.at = nil
    run(20)
    check(mob.hits > 8, 'also when it stands at the same point: ' .. mob.hits)
    send('letgo'); run(15)

    -- (seen in the game: beside an obstacle he crept after it, at a quarter of his speed)
    F.CELL = 1
    player = world({ string.rep('.', 60) }, 3, 1)
    W.vars.AUTOPLAY_RANGE = 40
    mob    = monster(6, 1)
    mob.tough, mob.chases = true, false
    send('autoplay', 'on')
    run(20, function() return (mob.hits or 0) > 0 end)
    local gap = 0
    W.each = function()
        mob.p.x = math.min(mob.p.x + 1.2, 55)
        gap     = math.max(gap, far(player.p, mob.p))
    end
    run(35)
    check(gap < 7, 'it keeps up in a passage of one yalm, yalms behind: ' .. gap)
    send('letgo'); run(15)
    F.CELL = 8

    player = world(OPEN, 3, 4)
    local one, two, away = monster(4, 4), monster(3, 6), monster(7, 7)
    away.level = 50
    one.target, two.target = player, player
    send('autoplay', 'on')
    check(run(60, function() return one.hp <= 0 and two.hp <= 0 end), 'two attackers, one after the other')
    check(far(player.p, drives[2].camp) < 12 and away.hp == 100, 'near the camp')
    send('letgo'); run(15)
end

-----------------------------------
-- somebody else's monster
-----------------------------------
do
    world(OPEN, 3, 4)
    W.vars.AUTOPLAY_RANGE = 40
    local mob = monster(7, 4)
    send('autoplay', 'on')
    run(4)
    check(drives[2].target and drives[2].target.id == mob.id, 'it chose the monster')
    mob.target, mob.chases = ent(1, 77, 'Stranger', mob.p.x + 1, mob.p.z), false
    run(3)
    check(not drives[2].target and not W.player.target, 'a stranger was faster: left alone')
    send('letgo'); run(15)
end

-----------------------------------
-- with a squad camp
-----------------------------------
do
    local player = world(OPEN, 3, 4)
    local spot   = F.at(4, 4)
    local mate   = ent(5, 16002000, 'Mate', spot.x, spot.z)
    W.party[2]   = mate
    local idle, brought = monster(4, 5), monster(9, 8)
    local info = { fight = 16 }
    xi.squad.campInfo = function() return info end
    send('autoplay', 'on')
    run(10)
    check(not drives[2].target and idle.hp == 100, 'with a squad camp it pulls nothing')
    brought.target = mate
    brought.p = { x = F.at(8, 8).x, y = 0, z = F.at(8, 8).z, rot = 0 }
    brought.chases = false
    run(5)
    check(not drives[2].target, 'the puller is still far away with it')
    brought.chases = true
    check(run(40, function() return brought.hp <= 0 end), 'it fights what the puller brings')
    W.locals.SQUAD_ATTACK_TARGET, W.locals.SQUAD_ATTACK_ZONE = idle:getTargID(), 100
    check(run(40, function() return idle.hp <= 0 end), 'and what you order')
    xi.squad.campInfo = nil
    send('letgo'); run(15)
end

-----------------------------------
-- casting, sleep, resting
-----------------------------------
do
    local player = world(OPEN, 3, 4)
    W.vars.AUTOPLAY_RANGE = 40
    local mob = monster(4, 4)
    mob.tough, mob.target = true, player
    send('autoplay', 'on')
    run(12)
    check((mob.hits or 0) > 0, 'it fights before the spell')
    W.casting = true
    tick()
    local at = player:getPos()
    mob.chases = false
    mob.p = { x = mob.p.x + 14, y = 0, z = mob.p.z, rot = 0 }
    run(8)
    check(far(player.p, at) < 0.3, 'it stands still while it casts: ' .. far(player.p, at))
    W.casting = false
    mob.hits  = 0
    check(run(20, function() return mob.hits > 0 end), 'and goes on after the spell')
    W.asleep = true
    run(3)
    at = player:getPos()
    mob.p.x = mob.p.x - 14
    run(6)
    check(far(player.p, at) < 0.3, 'nor does it walk in its sleep')
    W.asleep = false
    run(12)
    -- a spell that began on the run while a monster is after a mate: rather run on
    mob.p.x = mob.p.x + 20
    run(4)
    W.casting = true
    at = player:getPos()
    run(4)
    check(far(player.p, at) > 3, 'a spell begun on the run does not stop it in a chase')
    W.casting = false
    send('letgo'); run(15)
end

-----------------------------------
-- nobody is at the PC: low health is no reason to stop
-----------------------------------
do
    local player = world(OPEN, 3, 4)
    local mob    = monster(4, 4)
    mob.tough, mob.target = true, player
    send('autoplay', 'on')
    run(12)
    player.hp, mob.hits = 7, 0
    run(10)
    check(drives[2] and not drives[2].leaving and player.target == mob and mob.hits > 5, 'it fights on with 7 of 100 health')
    mob.tough = false
    check(run(20, function() return mob.hp <= 0 end) and drives[2], 'to the end')
    send('letgo'); run(15)
end

-----------------------------------
-- resting
-----------------------------------
do
    local player = world(OPEN, 3, 4)
    local camp   = player:getPos()
    local mob    = monster(5, 4)
    send('autoplay', 'on')
    run(8)
    player.hp = 50
    check(run(40, function() return mob.hp <= 0 end) and not W.effects[33], 'it does not sit in the fight')
    local ends  = clock
    local next_ = monster(5, 5)
    check(run(50, function() return W.effects[33] end) and far(player.p, camp) < 0.5, 'after the fight it sits down, at the camp')
    check(clock - ends >= 4, 'not before its gambits had time for a cure')
    send('autoplay', '')
    check(saw('resting'), 'and says so')
    run(100)
    check(W.effects[33] and next_.hp == 100 and not player.target, 'no new monster while it rests')
    check(W.mode and drives[2].stalls == 0, 'still played by the server')
    local n = run(200, function() return not W.effects[33] end)
    check(n and player.hp >= 95, 'recovered, it stands up, health: ' .. player.hp)
    check(run(40, function() return next_.hp <= 0 end) and W.sits == 1, 'and goes on with the next one')

    -- a little hurt is no reason
    player.hp = 75
    run(40)
    check(not W.effects[33], 'with 75 it does not sit')
    -- attacked while it rests: a monster that comes, before the first blow
    player.hp = 40
    check(run(20, function() return W.effects[33] end), 'with 40 it does')
    run(5)
    local foe = monster(4, 5)
    foe.target = player
    tick()
    check(not W.effects[33] and player.target == foe, 'attacked, it stands up at once and fights')
    check(run(40, function() return foe.hp <= 0 end) and run(60, function() return W.effects[33] end), 'and sits down again after it')
    -- hit by something it does not see: the server ends the rest, and it does not sit and stand all the time
    local sits = W.sits
    W.hurt = true
    run(50)
    check(W.sits - sits <= 6 and W.sits > sits, 'a pause before it sits again: ' .. W.sits - sits)
    W.hurt = nil
    -- letting go while it sits
    check(run(20, function() return W.effects[33] end), 'it sits again')
    send('letgo')
    check(run(15, function() return not drives[2] end) and W.mode == false, 'letgo while it rests')
end

-- magic
do
    local player = world(OPEN, 3, 4)
    player.mp, player.job = 20, 1
    send('autoplay', 'on')
    run(40)
    check(not W.effects[33], 'a Warrior does not rest for MP')
    player.job = 3
    check(run(20, function() return W.effects[33] end), 'a White Mage does')
    check(run(400, function() return not W.effects[33] end) and player.mp >= 90, 'until it has MP again: ' .. player.mp)
    -- not in a spell
    player.mp, W.casting = 10, true
    run(30)
    check(not W.effects[33], 'it does not sit down in a spell')
    W.casting = false
    check(run(20, function() return W.effects[33] end), 'but after it')
    send('letgo'); run(15)
end

-- resting brings nothing (a disease, an avatar that is out): it does not sit there for ever
do
    local player = world(OPEN, 3, 4)
    local mob    = monster(5, 4)
    player.hp, W.sick = 40, true
    send('autoplay', 'on')
    check(run(40, function() return W.effects[33] end), 'it sits')
    local n = run(300, function() return mob.hp <= 0 end)
    check(n and n > 120, 'when resting brings nothing it goes on after a while, ticks: ' .. tostring(n))
    run(60)
    check(not W.effects[33], 'and does not sit down again at once')
    check(run(400, function() return W.effects[33] end), 'later it tries again')
    send('letgo'); run(15)
end

-- /logout sits down too: hands off
do
    local player = world(OPEN, 3, 4)
    send('autoplay', 'on')
    run(4)
    W.effects[33], W.effects[74], W.sat = true, true, clock
    run(20)
    check(W.effects[33], 'it does not break off a /logout')
    W.effects[74] = nil
    tick()
    check(not W.effects[33], 'without one it stands up when it needs no rest')
    send('letgo'); run(15)
end

-- at a squad camp: as the mates, until full, and not at all when the camp's rest is off
do
    local player = world(OPEN, 3, 4)
    local info, on = { fight = 16 }, true
    xi.squad.campInfo   = function() return info end
    xi.squad.campRestOn = function() return on end
    send('autoplay', 'on')
    run(20)
    check(not W.effects[33], 'full: it stands at the squad camp')
    player.hp = 85
    check(run(20, function() return W.effects[33] end), 'hurt a little: it rests as the mates do')
    check(run(300, function() return not W.effects[33] end) and player.hp == 100, 'until it is full')
    player.hp, on = 30, false
    run(60)
    check(not W.effects[33], 'the camp rest is off: it stays on its feet')
    xi.squad.campInfo, xi.squad.campRestOn = nil, nil
    send('letgo'); run(15)
end

-----------------------------------
-- death: it waits for a raise, and goes on after it
-----------------------------------
local function fall(player, col, row)
    local spot = F.at(col, row)
    player.p = { x = spot.x, y = 0, z = spot.z, rot = 0 }
    player.hp, player.target, W.effects[33], W.changed = 0, nil, nil, true
end
do
    local player = world(WALL, 3, 4)
    W.walls = free
    local camp = player:getPos()
    send('autoplay', 'on')
    run(4)
    fall(player, 8, 4)
    run(3)
    check(drives[2] and player.listener and saw('You fell') and W.mode == false, 'it fell: it waits, and the client has its menu')
    send('autoplay', '')
    check(saw('waiting for a raise'), 'and says so')
    local sent = #W.course
    run(500)
    check(drives[2] and #W.course == sent and not W.mode and player.hp == 0, 'for minutes, and tells the client nothing')
    -- raised, with a tenth of its health
    local mob = monster(4, 4)
    player.hp, W.effects[1], W.changed, player.rising = 10, true, true, true
    run(5)
    check(drives[2].fell and not W.mode, 'it waits until it has got up')
    player.rising, W.changed = nil, true
    check(run(20, function() return W.mode end), 'raised: the server moves it again')
    check(run(150, function() return far(player.p, camp) < 0.4 end), 'it walks back to the camp, around the wall')
    check(run(30, function() return W.effects[33] end), 'and rests')
    check(run(400, function() return not W.effects[33] end), 'until it has recovered')
    run(40)
    check(mob.hp == 100 and not player.target, 'it goes for nothing while it is weak')
    W.effects[1] = nil
    check(run(60, function() return mob.hp <= 0 end), 'then it goes on')

    -- weak and attacked
    fall(player, 3, 5)
    run(10)
    player.hp, W.effects[1] = 10, true
    local foe = monster(3, 6)
    foe.target = player
    check(run(60, function() return foe.hp <= 0 end), 'attacked, it fights even so')

    -- the ways out while it lies there
    fall(player, 3, 5)
    run(5)
    send('letgo')
    check(run(3, function() return not drives[2] end) and not player.listener, 'letgo while it lies there')

    player = world(OPEN, 3, 4)
    W.vars.AUTOPLAY_MINUTES = 120
    send('autoplay', 'on')
    run(4)
    fall(player, 4, 4)
    run(5)
    clock = clock + 7200
    check(run(3, function() return not drives[2] end) and saw('the time is up'), 'the time limit while it lies there')

    player = world(OPEN, 3, 4)
    send('autoplay', 'on')
    run(4)
    fall(player, 4, 4)
    run(5)
    player.zone = 101
    check(run(3, function() return not drives[2] end) and saw('you left the area'), 'the home point while it lies there')

    -- no way back: it stays where it is
    player = world({ '...#....', '...#....', '...#....' }, 2, 2)
    send('autoplay', 'on')
    run(4)
    fall(player, 7, 2)
    run(5)
    player.hp = 30
    check(run(40, function() return W.effects[33] end) and drives[2] and saw('No way back') and far(player.p, F.at(7, 2)) < 0.5, 'no way back: this is the camp now, and it rests')
    local near = monster(6, 2)
    check(run(500, function() return near.hp <= 0 end), 'and goes on there')
    send('letgo'); run(15)
end

-----------------------------------
-- abilities from too far away
-----------------------------------
do
    local player  = world(OPEN, 3, 4)
    local mob     = monster(9, 4)
    local ability = { getRange = function() return 16 end }
    local provoke = overrides['xi.actions.abilities.provoke.onAbilityCheck']
    check(provoke(player, mob, ability) == 0, 'Provoke is as always when it is off')
    W.vars.AUTOPLAY_RANGE = 5
    send('autoplay', 'on')
    check(provoke(player, mob, ability) == 78, 'Provoke from too far away is refused')
    mob.p.x = player.p.x + 17.3
    check(provoke(player, mob, ability) == 0, 'from 16 yalms and both bodies it is not')
    send('letgo')
    check(not drives[2], 'letgo before the map was ready')
end

-----------------------------------
-- the ways out
-----------------------------------
local function begun(range)
    local player = world(OPEN, 3, 4)
    W.vars.AUTOPLAY_RANGE = range or 5
    send('autoplay', 'on')
    run(4)
    assert(drives[2] and W.mode)
    return player
end
do
    local player
    -- (seen with Owl: for the server somebody on the way over a zone line is as good as dead)
    player = begun()
    W.said = {}
    player.zoning = true
    run(5)
    check(drives[2] and not drives[2].fell and #W.said == 0, 'over a zone line: that is no fall')
    player.zoning = nil
    run(5)
    check(drives[2] and W.mode, 'the server refused the zone line: it goes on')
    player.zoning = true
    run(2)
    overrides['xi.player.onGameIn'](player, false, true)
    check(not drives[2] and saw('you changed the area') and not saw('You fell'), 'and the area change ends it')

    player = begun()
    overrides['xi.player.onGameIn'](player, false, true)
    check(not drives[2] and not player.listener and saw('you changed the area'), 'another area')

    begun()
    clock = clock + 100000
    run(20)
    check(drives[2] and W.mode, 'no time limit when none is set')
    W.said = {}
    send('autoplay', '')
    check(saw('On, waiting at the camp') and saw('no time limit'), 'and it says so')
    -- set while it runs: from now on
    W.said = {}
    send('autoplay', 'minutes 10')
    check(saw('On for another 10 minutes, '), 'a limit set while it runs counts from then')
    clock = clock + 590
    run(5)
    check(drives[2] and not drives[2].leaving, 'not before')
    send('autoplay', 'minutes 1')
    clock = clock + 50
    run(5)
    check(drives[2] and not drives[2].leaving, 'a new one counts from then again')
    send('autoplay', 'range 7')
    clock = clock + 10
    check(run(6, function() return not drives[2] end) and saw('the time is up'), 'the time limit, another setting does not move it')

    world(OPEN, 3, 4)
    W.vars.AUTOPLAY_MINUTES = 30
    send('autoplay', 'on')
    run(4)
    check(saw('On for 30 minutes'), 'a limit from before')
    send('autoplay', 'minutes off')
    clock = clock + 7200
    run(10)
    check(drives[2] and not drives[2].leaving, 'and it can be taken away while it runs')
    send('letgo'); run(15)

    begun()
    xi.autoplay.tick, W.keep = function() error('100% broken') end, xi.autoplay.tick
    tick()
    xi.autoplay.tick = W.keep
    check(not drives[2] and W.mode == false and saw('something went wrong') and log[#log]:find('something went wrong') and log[#log - 1]:find('100 broken'), 'an error of its own')

    -- let go on the run: it stops first
    player = begun(40)
    monster(8, 4).tough = true
    run(8)
    local last = player.p.x
    check(player.p.x - F.at(3, 4).x > 2, 'it runs')
    send('autoplay', 'off')
    while drives[2] do last = player.p.x; tick() end
    check(math.abs(player.p.x - last) < 0.1 and W.mode == false, 'it stands when it lets go')

    -- one key for on and off
    local function press()
        W.said = {}
        send('autoplay', 'toggle')
        return #W.said
    end
    player = world(OPEN, 3, 4)
    W.vars.AUTOPLAY_RANGE = 40
    clock = clock + 5
    check(press() == 1 and drives[2] and saw('On until you end it'), 'the key: on, one line')
    for i = 1, 20 do -- (held down for 8 seconds)
        tick()
        check(press() == 0 and drives[2] and not drives[2].leaving, 'the key repeats: nothing happens')
    end
    monster(8, 4).tough = true
    run(8)
    check(far(player.p, F.at(3, 4)) > 2 and press() == 1 and drives[2].leaving and saw('Switching off'), 'the key again, on the run: one line at once')
    check(press() == 0 and drives[2], 'pressed twice quickly')
    -- impatient, while it still lets go
    drives[2].leaveBy, W.deaf = clock + 60, true
    drives[2].stopped, drives[2].at = true, { x = player.p.x + 3, y = 0, z = player.p.z, rot = 0 }
    run(5)
    local old = drives[2]
    check(press() == 1 and drives[2] == old and saw('Still switching off'), 'pressed while it lets go: it says so')
    W.said = {}
    send('autoplay', 'on')
    check(drives[2] == old and saw('Still switching off'), 'nor does on begin again in between')
    W.said = {}
    send('autoplay', '')
    check(saw('switching off'), 'the status says it too')
    W.deaf, old.at = nil, player:getPos()
    W.said = {}
    check(run(5, function() return not drives[2] end) and saw('You have your keys back'), 'and the off line comes')
    run(3)
    check(press() == 1 and not drives[2] and saw('just switched off'), 'pressed a moment too late: it stays off')
    run(5)
    check(press() == 1 and drives[2] and saw('On until you end it'), 'later the key switches it on again')
    run(5)
    player.hp, W.changed = 0, true
    run(3)
    check(press() == 1 and saw('Switching off') and run(3, function() return not drives[2] end), 'the key ends it after a death too')
    run(5)
    check(press() == 1 and not drives[2] and saw('Not now'), 'and does not start it for a dead one')
    -- it ended by itself just before the key was pressed
    player = begun()
    clock = clock + 5
    drives[2].till = 0
    run(6, function() return not drives[2] end)
    check(press() == 1 and not drives[2] and saw('just switched off'), 'it had ended by itself: the key does not start it by mistake')
    W.said = {}
    send('autoplay', 'on')
    check(drives[2] and saw('On until you end it'), 'the word on does')
    W.said = {}
    send('letgo')
    check(#W.said == 1, 'letgo answers with one line at once')
    run(15)

    -- the client hears nothing any more
    player = begun(40)
    monster(8, 4).tough = true
    W.deaf = true
    local n = run(120, function() return not drives[2] end)
    check(n and n * 0.4 < 35 and saw('your game does not follow'), 'a lost connection, after seconds: ' .. tostring(n and n * 0.4))

    -- a monster nobody can reach
    player = world({ '...#....', '...#....', '...#....' }, 2, 2)
    W.vars.AUTOPLAY_RANGE = 40
    monster(7, 2)
    send('autoplay', 'on')
    check(run(40, function() return saw('No way to Wild Rabbit') end), 'no way to the monster: it says so')
    run(20)
    check(drives[2] and not drives[2].target and far(player.p, drives[2].camp) < 0.4, 'and stays at the camp')
    send('letgo'); run(15)
end

-----------------------------------
-- zone lines: whatever happens, it never walks into the area where the client leaves the zone
-----------------------------------
local LANE = { '............', '............', '............' }
-- a lane of 96 x 24 yalms; the exit crosses it at x 47 to 49
local function lane(col, box)
    local player = world(LANE, col, 2)
    EXITS[100]   = { box or { 'zt00', 48, 0, -12, 0, 2, 6, 24 } }
    W.vars.AUTOPLAY_RANGE = 60
    return player
end
local function mateAt(col)
    local spot = F.at(col, 2)
    W.party[2] = ent(1, 16002000, 'Mate', spot.x, spot.z)
    return W.party[2]
end
local function over() send('letgo'); run(15); EXITS[100] = nil end

do -- (seen in the game: a mage stands past the zone line, a monster goes for the mage, Owl runs after it and is in Kazham)
    local player, mate = lane(3), mateAt(8)
    local mob          = monster(4, 2)
    mob.tough, mob.sticky = true, true
    send('autoplay', 'on')
    run(30, function() return (mob.hits or 0) > 3 end)
    mob.target = mate
    run(150)
    check(not W.zoned, 'a monster runs to a mate behind the zone line: he stays here, not at ' .. tostring(W.zoned))
    check((mob.hits or 0) > 3 and drives[2] and far(player.p, drives[2].camp) < 0.4 and not player:isEngaged(), 'and waits at the camp with the weapon away')
    check(#W.said == 3, 'one line in the chat about it: ' .. #W.said .. ' ' .. tostring(W.said[#W.said]))
    run(300)
    local x = player.p.x
    check(#W.said == 3 and not W.zoned, 'and no more of them after two minutes')
    mob.hits = 0
    local second = monster(4, 2)
    second.target = mate
    second.chases = false
    check(run(40, function() return second.hp <= 0 end), 'meanwhile it fights what is on this side')
    mob.target = player
    check(run(60, function() return mob.hits > 3 end) and not W.zoned, 'and the first one as soon as it comes back')
    over()
end

do -- it stands in the area, or right behind it
    local player, mate = lane(3), mateAt(8)
    local mob          = monster(4, 2)
    mob.tough, mob.sticky, mob.chases, mob.target = true, true, false, mate
    mob.p.x = 47.5
    send('autoplay', 'on')
    check(run(60, function() return (mob.hits or 0) > 5 end) and not W.zoned, 'a monster in the area is fought from here when the weapon reaches it')
    run(60)
    check(mob.hits > 50 and not W.zoned and #W.said == 2, 'and he stands still there, hits: ' .. tostring(mob.hits))
    for x = 48, 62 do
        mob.p.x = x
        run(8)
    end
    check(not W.zoned and #W.said == 3, 'it walks on: he does not follow')
    mob.p.x, mob.hits = 40, 0
    check(run(40, function() return mob.hits > 5 end), 'it is back: he fights on')
    over()
end

do -- he waits beside the exit, and one comes to him through it
    local player = lane(3)
    player.p.x   = 45.4
    local mob    = monster(8, 2)
    send('autoplay', 'on')
    run(20)
    mob.tough, mob.chases, mob.target = true, false, player
    mob.p.x = 47.6
    check(run(20, function() return (mob.hits or 0) > 3 end) and not W.zoned, 'one that comes to him through the exit is fought at once')
    over()

    -- a rest is not broken off for a monster that walks around on the other side
    player       = lane(3)
    local mate   = mateAt(9)
    mob          = monster(8, 2)
    mob.target, mob.sticky, mob.chases = mate, true, false
    W.vars.AUTOPLAY_RANGE = 90
    player.hp    = 30
    local way, broken = 0.5, 0
    W.each = function()
        mob.p.x = mob.p.x + way
        if mob.p.x > 90 then way = -0.5 elseif mob.p.x < 54 then way = 0.5 end
        if W.effects[33] then W.was = true elseif W.was then W.was, broken = false, broken + 1 end
    end
    send('autoplay', 'on')
    run(300)
    check(broken <= 3 and player.hp >= 70 and not W.zoned, 'he rests while it walks around over there, broken off: ' .. broken)
    over()
end

do -- a monster runs through the exit while he is right behind it, and to and fro there
    local player, mate = lane(3), mateAt(8)
    local mob          = monster(4, 2)
    mob.tough, mob.sticky, mob.chases = true, true, false
    send('autoplay', 'on')
    run(30, function() return (mob.hits or 0) > 2 end)
    mob.target = mate
    local way = 2
    W.each = function()
        mob.p.x = mob.p.x + way
        if mob.p.x > 60 then way = -2 elseif mob.p.x < 30 then way = 2 end
    end
    mob.hits = 0
    run(400)
    check(not W.zoned, 'to and fro through the exit: never after it, not at ' .. tostring(W.zoned))
    check(mob.hits > 5 and #W.said == 3, 'and hit when it passes: ' .. mob.hits)
    over()
end

do -- your attack order, and a free monster behind the exit
    local player = lane(3)
    local mob    = monster(8, 2)
    send('autoplay', 'on')
    run(200)
    check(not W.zoned and mob.hp == 100 and #W.said <= 3 and not player:isEngaged(), 'a free monster behind the exit is left alone')
    W.locals.SQUAD_ATTACK_TARGET, W.locals.SQUAD_ATTACK_ZONE = mob.id % 4096, 100
    W.player.getEntity = function(_, targid) return targid == mob:getTargID() and mob or nil end
    run(400)
    check(not W.zoned and #W.said <= 3 and far(player.p, drives[2].camp) < 0.4, 'an attack order on it does not lead through the exit either, lines: ' .. #W.said)
    over()
end

for _, x in ipairs({ 46.9, 46.2, 45, 49.1, 50 }) do -- switched on right beside it, on either side
    local player = lane(3)
    player.p.x   = x
    local inside = x < 48 and 1 or -1
    local mob, other = monster(3, 2), monster(9, 2)
    mob.p.x, other.p.x = 48 - 14 * inside, 48 + 14 * inside
    mob.each = nil
    send('autoplay', 'on')
    run(20)
    check(not W.zoned and drives[2], string.format('switched on at %.1f', x))
    check(run(60, function() return mob.hp <= 0 end) and other.hp == 100, 'it kills the monster on its side')
    run(60)
    check(not W.zoned and far(player.p, { x = x, z = -12 }) < 2.5 and not drives[2].way, 'is back beside the exit and stands: ' .. player.p.x)
    check(#W.said == 2 or #W.said == 3, 'lines: ' .. #W.said)
    -- a monster stands in him, between him and the camp side: the step back would lead into the exit
    mob = monster(3, 2)
    mob.tough, mob.chases, mob.target = true, false, player
    mob.p.x = player.p.x - 0.2 * inside
    run(60)
    check(not W.zoned and mob.hits and mob.hits > 5, 'the step back from a monster does not lead into it: ' .. tostring(W.zoned))
    over()
end

do -- where there is a way around the area, it is taken
    local player = world(OPEN, 3, 2)
    EXITS[100]   = { { 'zt00', 40, 0, -10, 0, 2, 6, 24 } }
    W.vars.AUTOPLAY_RANGE = 60
    local mob = monster(8, 2)
    send('autoplay', 'on')
    check(run(100, function() return mob.hp <= 0 end) and not W.zoned, 'around the end of the area to a monster behind it')
    check(run(100, function() return far(player.p, drives[2].camp) < 0.4 end) and not W.zoned, 'and back')
    over()
end

do -- anything goes: exits at any angle, monsters that run about and change their minds, he begins anywhere
    math.randomseed(11)
    local over_it, fought, lines, stood = nil, 0, 0, 0
    for round = 1, 60 do
        local player = world(OPEN, math.random(2, 9), math.random(2, 7))
        EXITS[100]   = {}
        for i = 1, math.random(1, 3) do
            EXITS[100][i] = { 'zt0' .. i, math.random(10, 70), 0, -math.random(10, 54), math.random() * 6.28, 2, 6, math.random(10, 40) }
        end
        if not inExit(player.p) then
            W.vars.AUTOPLAY_RANGE = 60
            local mate = mateAt(math.random(2, 9))
            for i = 1, 3 do
                local mob = monster(math.random(2, 9), math.random(2, 7))
                mob.tough, mob.sticky = i < 3, true
                mob.target = ({ mate, player })[math.random(3)]
            end
            W.each = function()
                for _, mob in ipairs(W.mobs) do
                    if math.random(50) == 1 then mob.target = math.random(2) == 1 and mate or player end
                end
                if math.random(60) == 1 then mate.p = F.at(math.random(2, 9), math.random(2, 7)) end
            end
            send('autoplay', 'on')
            run(200)
            over_it = over_it or W.zoned and string.format('round %d at %s', round, W.zoned)
            local told = 0
            for _, line in ipairs(W.said) do told = told + (line:find('past a zone line', 1, true) and 1 or 0) end
            lines   = math.max(lines, told, #W.said - 3) -- (two at the start, and the camp may have to move once)
            stood   = stood + (drives[2] and 1 or 0)
            for _, mob in ipairs(W.mobs) do fought = fought + (mob.hits or 0) end
            over()
        end
    end
    check(not over_it, 'sixty wild rounds: never into an exit, not in ' .. tostring(over_it))
    check(fought > 1000 and stood > 40, string.format('and it fought: %d hits, %d rounds to the end', fought, stood))
    check(lines <= 1, 'at most one line about the exits: ' .. lines)
end

do -- a zone without data: as before
    lane(3)
    EXITS[100] = nil
    local mob  = monster(8, 2)
    send('autoplay', 'on')
    check(run(60, function() return mob.hp <= 0 end), 'without zone line data it plays as before')
    over()
end

-----------------------------------
-- adds: the party's fight, as the mates see it (campTarget in lua/bots.lua)
-----------------------------------
local first = 0 -- (the log before this case)
-- at a squad camp where he stands, with a mate dx yalms beside it
local function atCamp(rows, col, row, fight, dx)
    local player = world(rows, col, row)
    local c      = { x = player.p.x, y = 0, z = player.p.z, fight = fight or 20 }
    first        = #log
    xi.squad.campInfo = function() return c end
    local mate = ent(1, 16002000, 'Mate', player.p.x + dx, player.p.z)
    W.party[2] = mate
    return player, mate, c
end
-- a monster that fights this one and stands so many yalms beside it
local function on(whom, dx, name)
    local mob = monster(1, 1, name or 'Goblin_Smithy')
    mob.p     = { x = whom.p.x + (dx or 0), y = 0, z = whom.p.z, rot = 0 }
    mob.target, mob.sticky, mob.chases, mob.tough = whom, true, false, true
    return mob
end
local function lines(text)
    local n = 0
    for i = first + 1, #log do n = n + (log[i]:find(text, 1, true) and 1 or 0) end
    return n
end
local function done()
    xi.squad.campInfo, SquadPartyFoes = nil, nil
    over()
end

do -- (seen with Owl in Yuhtunga Jungle) a monster runs from him to a mate at a wall. What lies behind the wall is no way to it
    local player, mate = atCamp({ '........', '...#....', '...#....' }, 2, 3, 20, 14.5)
    EXITS[100]         = nil
    F.write(file, { '...#....', '...#....', '...#....' })
    local mob          = monster(2, 3)
    mob.tough, mob.sticky, mob.chases = true, true, false
    W.each = function()
        local to = mob.target and { x = math.min(23.8, mob.target.p.x), y = 0, z = mob.target.p.z }
        if to and far(mob.p, to) > 0.1 and mob.target ~= player then toward(mob, to, 2, 0) end
    end
    mate.p.x = 23.9
    send('autoplay', 'on')
    run(20)
    for _ = 1, 4 do
        mob.target = player
        mob.p.x    = 10
        run(8)
        mob.target, mob.hits = mate, 0
        run(12)
        check(not saw('No way') and mob.hits > 0, 'a monster runs to a mate at a wall: he follows and does not call it unreachable, hits: ' .. mob.hits)
    end
    done()
end

do -- its own target dies, an add is on a mate a little outside the camp's circle
    local player, mate = atCamp(OPEN, 2, 4, 20, 24)
    local first        = monster(2, 4)
    first.target       = player
    send('autoplay', 'on')
    run(4)
    local add = on(mate, 2)
    check(run(30, function() return first.hp <= 0 end) and (add.hits or 0) == 0, 'while its own target lives it stays on that')
    local least = math.huge
    local n = run(30, function() least = math.min(least, far(player.p, add.p)); return (add.hits or 0) > 2 end)
    check(n and n < 20, 'then the add on a mate 24 yalms out, at once, ticks: ' .. tostring(n))
    done()
    player, mate = atCamp(OPEN, 2, 4, 20, 19)
    add          = on(mate, 10)
    send('autoplay', 'on')
    run(30)
    check(not player:isEngaged() and far(player.p, drives[2].camp) < 0.5, 'not one out there that is not beside its mate')
    done()
end

do -- a small engage distance
    local player, mate = atCamp(OPEN, 3, 4, 5, 8)
    local add          = on(mate, 1)
    send('autoplay', 'on')
    check(run(30, function() return (add.hits or 0) > 2 end), 'engage distance 5: an add beside a mate 8 yalms out is his fight too')
    done()
end

do -- the mates' own ways to know: whom a member fights, and the server's answer
    local player, mate = atCamp(OPEN, 3, 4, 20, 8)
    player.getNotorietyList, mate.getNotorietyList = function() return {} end, function() return {} end
    local add = on(mate, 2)
    send('autoplay', 'on')
    run(10)
    check(not player:isEngaged(), 'nobody knows of it')
    mate.target = add
    check(run(20, function() return (add.hits or 0) > 2 end), 'a mate fights it: he does too')
    mate.target, add.hp = nil, 0
    run(20)
    local other, asked = on(mate, 2), {}
    SquadPartyFoes = function(who, x, _, z, radius)
        assert(who == player)
        asked[radius] = true
        if far(other.p, { x = x, z = z }) <= radius then return 1, other.name, other:getTargID() end
        return 0, '', 0
    end
    check(run(20, function() return (other.hits or 0) > 2 end), 'the server knows of it: he fights it')
    other.hp = 0
    other    = on(mate, 2)
    mate.p.x, other.p.x = player.p.x + 28, player.p.x + 29
    check(run(30, function() return (other.hits or 0) > 2 end) and asked[20] and asked[40], 'and asked again, further out')
    SquadPartyFoes = function() error('broken') end
    run(5)
    check(drives[2], 'an error in there does not end it')
    done()
end

do -- strangers, and the monster that is still being pulled
    local player, mate, c = atCamp(OPEN, 3, 4, 20, 4)
    local stranger        = ent(1, 5, 'Stranger', player.p.x + 6, player.p.z)
    local theirs          = on(stranger, 2)
    send('autoplay', 'on')
    run(40)
    check(theirs.hits == nil and not player:isEngaged(), 'never a monster that fights only strangers')
    local pulled          = on(mate, 11)
    c.state, c.targetEnt  = 'pulling', pulled
    c.pullerBot           = mate.id
    run(20)
    check(pulled.hits == nil and not player:isEngaged() and far(player.p, c) < 0.5, 'nobody runs out to the pull')
    check(lines('goes home') == 0, 'and that is nothing for the log')
    pulled.p.x = c.x + 8
    check(run(20, function() return (pulled.hits or 0) > 0 end), 'it is at the camp: now he does')
    pulled.hp = 0
    pulled    = on(player, 14)
    c.targetEnt = pulled
    check(run(20, function() return (pulled.hits or 0) > 0 end), 'or it has turned to somebody else')
    done()
end

-- the pulled monster goes before its links, as the mates see it since server v0.5.9 (the real xi.bots.linkWaits of lua/bots.lua)
local function realLinkWaits()
    local f = assert(io.open(root .. '/modules/custom/lua/bots.lua', 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    local flee = assert(s:match('\nlocal CAMP_PULL_FLEE_HP = %d+'), 'bots.lua: CAMP_PULL_FLEE_HP was not found')
    local wait = assert(s:match('\nxi%.bots%.PULL_LINK_WAIT = %d+'), 'bots.lua: PULL_LINK_WAIT was not found')
    local body = assert(s:match('\nxi%.bots%.linkWaits = function.-\nend\n'), 'bots.lua: linkWaits was not found')
    xi.bots    = {}
    xi.v2      = { member = { isCampPuller = function(camp, who) return camp.pullerBot == who:getID() end } } -- (v2/member.lua, a mate as the puller)
    local func = assert(loadstring(flee .. wait .. body))
    setfenv(func, setmetatable({ os = { time = function() return math.floor(clock) end } }, { __index = _G }))()
end

for _, asked in ipairs({ true, false }) do -- (with the server's own answer, and with the lists of hate alone)
    local how = asked and '' or ' (without SquadPartyFoes)'
    -- the mate comes home with its monster, 14 yalms out, and a link that runs in front of it
    local function pull()
        local player, mate, c = atCamp(OPEN, 3, 4, 20, 6)
        realLinkWaits()
        local pulled, link    = on(mate, 8), on(mate, -2)
        c.state, c.targetEnt, c.pullerBot, c.pullStart = 'pulling', pulled, mate.id, math.floor(clock)
        SquadPartyFoes = asked and function(_, x, _, z, radius)
            local best, bestAt, n = nil, radius, 0
            for _, mob in ipairs(W.mobs) do
                local at = far(mob.p, { x = x, z = z })
                if mob.hp > 0 and mob.target and at <= radius then
                    n = n + 1
                    if at <= bestAt then best, bestAt = mob, at end
                end
            end
            return n, best and best.name or '', best and best:getTargID() or 0
        end or nil
        send('autoplay', 'on')
        return player, mate, c, pulled, link
    end
    local function finished()
        xi.bots, xi.v2 = nil, nil
        done()
    end

    local player, mate, c, pulled, link = pull()
    run(10)
    check(not player:isEngaged() and link.hits == nil, 'the link is first at the camp: he leaves it' .. how)
    pulled.p.x = c.x + 9
    check(run(15, function() return (pulled.hits or 0) > 2 end) and link.hits == nil, 'the pulled one is in, its puller not quite: he takes that one' .. how)
    c.state, c.targetEnt, W.locals.SQUAD_CAMP_FOCUS = 'idle', nil, pulled:getTargID()
    run(5)
    check(player.target == pulled, 'and stays on it' .. how)
    pulled.hp, W.locals.SQUAD_CAMP_FOCUS = 0, nil
    check(run(20, function() return (link.hits or 0) > 2 end), 'then the link' .. how)
    finished()

    player, mate, c, pulled, link = pull()
    local other = ent(1, 16002001, 'Other', c.x + 1, c.z)
    W.party[3]  = other
    other.target = link
    run(10)
    check(not player:isEngaged() and link.hits == nil, 'the link still waits when a mate hits it already (since v0.5.10)' .. how)
    finished()

    player, mate, c, pulled, link = pull()
    link.target = player
    check(run(15, function() return (link.hits or 0) > 2 end), 'a link on somebody else is fought at once' .. how)
    finished()

    player, mate, c, pulled, link = pull()
    mate.hp = 30
    check(run(15, function() return (link.hits or 0) > 2 end), 'the puller is badly hurt: help at once' .. how)
    finished()

    player, mate, c, pulled, link = pull()
    run(15)
    check(link.hits == nil, '(it waits)' .. how)
    check(run(20, function() return (link.hits or 0) > 2 end), 'the pulled one never comes: the link after 8 seconds' .. how)
    finished()

    player, mate, c, pulled, link = pull()
    xi.bots.linkWaits = function() error('broken') end
    check(run(15, function() return (link.hits or 0) > 2 end) and drives[2], 'an error in there does not end it' .. how)
    finished()
end

for _, role in ipairs({ 1, 0 }) do -- a mate has a link nobody claimed yet, another one the claimed monster
    local player, mate    = atCamp(OPEN, 3, 4, 20, 5)
    W.vars.SQUAD_PROLE_ME = role
    local other           = ent(1, 16002001, 'Other', player.p.x - 4, player.p.z)
    W.party[3]            = other
    local link, claimed   = on(mate, 1), on(other, -1)
    mate.target, other.target = link, claimed
    W.each = function() link.claimed, claimed.claimed = player.target == link and (link.hits or 0) > 0, true end
    send('autoplay', 'on')
    run(8)
    check(player.target == (role == 1 and claimed or link), role == 1 and 'the tank takes the claimed one first' or 'anybody else goes by the order of the party')
    done()
end

do -- a pet of the party holds it: nobody else's
    local player, mate = atCamp(OPEN, 3, 4, 20, 4)
    mate.pet           = ent(2, 16003000, 'Wyvern', player.p.x + 6, player.p.z)
    local mob          = on(mate, 3)
    send('autoplay', 'on')
    run(20)
    mob.target, mob.hits = mate.pet, 0
    W.each = function() mob.claimed = false end
    run(20)
    check(mob.hits > 10 and player.target == mob, 'a mate\'s pet has it and the claim is gone: he fights on')
    done()
end

do -- one that he really cannot reach, on a mate: he stands by, and does not sit down
    local player = world({ '....#...', '....#...', '....#...' }, 2, 2)
    local c      = { x = player.p.x, y = 0, z = player.p.z, fight = 20 }
    xi.squad.campInfo = function() return c end
    local mate   = ent(1, 16002000, 'Mate', 42, player.p.z)
    W.party[2]   = mate
    c.fight      = 20
    c.x          = 24
    player.hp    = 40
    local mob    = on(mate, 0)
    mob.p.x      = 41
    send('autoplay', 'on')
    W.sits = 0
    run(100)
    check(player.p.x > 28 and not W.zoned, 'he goes as near as he can: ' .. player.p.x)
    check(W.sits == 0 and drives[2], 'and neither sits down nor goes home while the party fights')
    local said = 0
    for _, line in ipairs(W.said) do said = said + (line:find('No way', 1, true) and 1 or 0) end
    check(said == 1, 'one line about it: ' .. said)
    local other = on(mate, -14)
    check(run(20, function() return (other.hits or 0) > 2 end), 'one that he can reach comes first')
    other.hp, mob.p.x = 0, 27
    local n = run(40, function() return (mob.hits or 0) > 2 end)
    check(n and n < 25, 'and this one soon after it comes over, ticks: ' .. tostring(n))
    mob.hp = 0
    check(run(60, function() return W.sits > 0 end), 'when all is over he rests')
    done()
end

do -- the log says why he goes home
    local player, mate = atCamp(OPEN, 2, 4, 20, 10)
    local mob          = on(mate, 2)
    mob.hp             = 87
    send('autoplay', 'on')
    run(20)
    mate.p.x, mob.p.x = player.p.x + 55, player.p.x + 57
    run(100)
    check(far(player.p, drives[2].camp) < 0.5, 'too far out: he goes home')
    check(lines(string.format('Goblin_Smithy %d is %.0f yalms from the camp, on Mate: too far out', mob.id, mob.p.x - 12)) == 1, 'the log has the monster, where, on whom and why: ' .. log[#log])
    check(lines('yalms from the camp') == 1, 'in one line, not ' .. lines('yalms from the camp'))
    done()
    -- one that he never had
    player, mate = atCamp(OPEN, 2, 4, 20, 30)
    mob          = on(mate, 12)
    send('autoplay', 'on')
    run(200)
    check(lines('Xctltest goes home: Goblin_Smithy ' .. mob.id .. ' is 42 yalms') == 1 and lines('yalms from the camp') == 1, 'the same for one he never had, lines: ' .. lines('yalms from'))
    done()
end

-----------------------------------
-- the tank walks a monster that is on it to the camp spot (xi.bots.campTankTurn in lua/bots.lua does it for a bot)
-----------------------------------
local function tankCamp(row, fight, dx)
    local player, mate, c = atCamp(OPEN, 3, row or 4, fight, dx or 14)
    W.vars.SQUAD_PROLE_ME = 1
    return player, mate, c
end
-- how often he turns around in so many ticks
local function turns(ticks)
    local n, way, from = 0, 0, W.player.p.x
    run(ticks, function()
        local by = W.player.p.x - from
        if math.abs(by) > 1.5 then
            local now = by > 0 and 1 or -1
            if way ~= 0 and now ~= way then n = n + 1 end
            way, from = now, W.player.p.x
        end
    end)
    return n
end

for _, role in ipairs({ 1, 17, 0, 2, 18, 'no camp' }) do -- (17: tank and more, as the menu stores it. 18: other roles)
    local player, mate, c = tankCamp()
    local tank            = role == 1 or role == 17
    W.vars.SQUAD_PROLE_ME = role == 'no camp' and 1 or role
    if role == 'no camp' then xi.squad.campInfo = nil end
    local mob             = on(mate, 1)
    mob.chases            = nil
    send('autoplay', 'on')
    check(run(30, function() return (mob.hits or 0) > 3 end) and far(player.p, c) > 8, 'on a mate it is fought where it is')
    run(10)
    check(far(player.p, c) > 8, 'and as long as it is on the mate')
    mob.target = player
    run(12)
    if tank then
        check(far(player.p, c) < 2 and far(mob.p, c) < 4.5, string.format('on him it comes to the camp: he %.1f, it %.1f yalms from it', far(player.p, c), far(mob.p, c)))
        mob.hits = 0
        check(turns(40) == 0 and mob.hits > 35, 'and is fought there, he stands: ' .. mob.hits)
    else
        check(far(player.p, c) > 8, 'nothing of that with role ' .. tostring(role))
    end
    done()
end

do -- one that does not come, and one that cannot
    local player, _, c = tankCamp()
    local mob          = on(player, 12)
    send('autoplay', 'on')
    run(60)
    mob.hits = 0
    check(turns(300) == 0 and mob.hits > 280, 'one that does not come is fought where it stands: ' .. mob.hits)
    mob.p.x, mob.chases = mob.p.x + 5, nil
    check(run(60, function() return far(mob.p, c) < 4.5 end), 'when it moves on its own he tries again')
    done()

    for _, what in ipairs({ 'casting', 'asleep', 'bound' }) do
        player, _, c = tankCamp()
        mob          = on(player, 12)
        mob[what]    = true
        send('autoplay', 'on')
        run(25)
        mob.hits = 0
        check(turns(60) == 0 and mob.hits > 55, what .. ': he stays with it, hits: ' .. mob.hits)
        done()
    end
end

do -- it falls asleep on the way, and wakes up
    local player, _, c = tankCamp()
    local mob          = on(player, 14)
    send('autoplay', 'on')
    run(8)
    mob.asleep = true
    run(40)
    check(far(player.p, mob.p) < 3.5, 'asleep on the way: he goes to it')
    mob.asleep, mob.chases = false, nil
    check(run(40, function() return far(mob.p, c) < 4.5 end), 'and walks on with it when it is awake')
    done()
end

do -- the numbers of the bots (one is missing: his own)
    xi.bots = { CAMP_TANK = { DEAD_ZONE = 9, IN = 2.5, THERE = 1.5, GIVE_UP = 15, RETRY = 10 } }
    local player, mate, c = tankCamp(4, 20, 8)
    local mob             = on(player, 8)
    mob.chases            = false
    send('autoplay', 'on')
    run(15)
    mob.hits, mob.chases = 0, nil
    run(30)
    check(mob.hits > 25 and far(player.p, c) > 3, 'the distances are read from xi.bots.CAMP_TANK')
    xi.bots = nil
    done()
end

do -- a camp spot that he cannot get to
    local player, _, c = tankCamp()
    EXITS[100]         = { { 'zt00', 32, 0, -32, 0, 2, 6, 64 } }
    c.x                = 40
    local mob          = on(player, 3)
    mob.chases         = nil
    send('autoplay', 'on')
    run(100)
    check(not W.zoned and mob.hits > 60, 'the camp spot past a zone line: he fights on this side, hits: ' .. tostring(mob.hits))
    done()
end

do -- a cast under way is not broken off
    local player, mate = tankCamp()
    local mob          = on(mate, 1)
    send('autoplay', 'on')
    run(30)
    mob.target, W.casting = player, true
    local at = player:getPos()
    run(6)
    check(far(player.p, at) < 0.3, 'first the cast, then the walk')
    W.casting = false
    done()
end

-----------------------------------
-- the tank fights from the far side, so that the monster looks away from the party (coordinator issue 629)
-----------------------------------
-- how many degrees beside this one the monster looks
local function beside(mob, who)
    local off = (mob.p.rot - look(mob.p, who.p)) % 256
    return math.min(off, 256 - off) * 360 / 256
end

-- He and the camp at one place, the monster on him 3 yalms west, and mages so many yalms from him: { x, z }, ... The monster
-- stays where it is, comes after him when he leaves its reach, and turns to its target.
local function turnCamp(mages, rows, col, row)
    local player, mate, c = atCamp(rows or OPEN, col or 5, row or 4, 20, 0)
    W.vars.SQUAD_PROLE_ME = 1
    W.party               = { player }
    for i, at in ipairs(mages) do
        local mage     = ent(1, 16002000 + i, 'Mage' .. i, player.p.x + at[1], player.p.z + at[2])
        W.party[i + 1] = mage
    end
    local mob  = on(player, -3)
    mob.steady = true
    -- what the test measures: ticks out of its reach, ticks in which he does not hit it, and how far he ran
    W.out, W.idle, W.ran, W.last, W.hits = 0, 0, 0, player:getPos(), nil
    W.each = function()
        if W.hits then
            W.out  = W.out + (far(player.p, mob.p) > 3.4 and 1 or 0)
            W.idle = W.idle + ((mob.hits or 0) == W.hits and 1 or 0)
        end
        if (mob.hits or 0) > 0 then W.hits = mob.hits end
        W.ran, W.last = W.ran + far(player.p, W.last), player:getPos()
    end
    return player, mob, c
end
local MAGES = { { 9, 3 }, { 10, -3 }, { 12, 0 } } -- (behind him: the monster looks at him and at them)

do -- the main case
    local player, mob = turnCamp(MAGES)
    send('autoplay', 'on')
    check(run(8, function() return (mob.hits or 0) > 0 end) and beside(mob, W.party[4]) < 10, '(it looks at the mages at first)')
    local n = run(25, function() return beside(mob, W.party[2]) > 120 and beside(mob, W.party[3]) > 120 and beside(mob, W.party[4]) > 120 end)
    check(n, 'he goes round, and it looks away from the mages')
    realPrint(string.format('  far side: in %.1f s, %.1f s out of reach, %.1f s without a hit, %.1f yalms', (n or 0) * 0.4, W.out * 0.4, W.idle * 0.4, W.ran))
    check(W.out == 0 and W.idle <= 2, string.format('always in its reach, ticks out of it: %d, without a hit: %d', W.out, W.idle))
    check(far(player.p, mob.p) < 3 and player.p.x < mob.p.x, 'he stands on the far side')
    check(lines('away from the party') == 1, 'the log has one line')
    run(10)
    W.ran = 0
    run(150)
    check(W.ran < 1, string.format('once: then he stands for a minute, he ran %.1f yalms', W.ran))
    -- it turns to a mate and back to him
    mob.target = W.party[4]
    mob.chases = false
    run(12)
    mob.target = player
    run(60)
    check(beside(mob, W.party[4]) > 90 and mob.target == player and far(player.p, mob.p) <= 3.4, 'it went for a mage and came back: it looks away again')
    done()
end

do -- it turns to a mate while he is on his way round
    local player, mob = turnCamp(MAGES)
    send('autoplay', 'on')
    check(run(20, function() return drives[2] and drives[2].trip end), '(on his way)')
    mob.target = W.party[2]
    run(2)
    check(not drives[2].trip, 'it goes for a mage: he breaks it off')
    mob.hits = 0
    run(30)
    check(mob.hits > 15, 'and fights it there, hits: ' .. mob.hits)
    done()
end

do -- when he does nothing of it
    local function stays(label, prepare, mages)
        local player, mob, c = turnCamp(mages or MAGES)
        local wants = prepare and prepare(player, mob, c)
        send('autoplay', 'on')
        run(50)
        check(W.ran < 3 and not drives[2].trip and lines('away from the party') == 0, string.format('%s: he stays, ran %.1f', label, W.ran))
        check(wants == false or mob.hits > 35, label .. ': and fights, hits: ' .. tostring(mob.hits))
        done()
    end
    stays('not the tank', function() W.vars.SQUAD_PROLE_ME = 2 end)
    stays('no squad camp', function() xi.squad.campInfo = nil end)
    stays('switched off', function() send('autoplay', 'turn off') end)
    stays('the mages are at its side', nil, { { -3, 10 }, { -4, 12 }, { -2, -11 } })
    stays('the mages are behind it', nil, { { -14, 1 } })
    stays('only a small angle', nil, { { 6, 10 } })
    stays('nobody but melee', nil, { { -1, 1 }, { 1, 1 } })
    stays('the last moments', function(_, mob) mob.hp = 15 end)
    stays('a monster that does not turn', function(_, mob) mob.stiff, mob.p.rot = true, 128 end, { { -14, 0 } })
    stays('it sleeps', function(_, mob) mob.asleep = true end)
    stays('it casts', function(_, mob) mob.casting = true end)
    stays('he casts', function() W.casting = true end, nil)
    stays('he uses a weapon skill', function() W.acting = 3 end)
    stays('Trick Attack is up behind him', function() W.party[2].hasStatusEffect = function(_, id) return id == 87 end end)
    stays('the mage stands with him or behind him on purpose', function() for i = 2, 4 do W.party[i].vars = { SQUAD_POSITION = i == 2 and 3 or 4 } end end)
    stays('the puller is out', function(_, _, c) c.state, c.pullerBot = 'pulling', W.party[2].id end, { { 12, 0 } })
end

do -- a mate that runs round behind him all the time (it stands where the monster looks): no dance
    local player, mob = turnCamp({ { 10, 0 } })
    local each = W.each
    W.each = function()
        each()
        local d = far(player.p, mob.p)
        if d > 0.5 then W.party[2].p = { x = mob.p.x + (player.p.x - mob.p.x) / d * 12, y = 0, z = mob.p.z + (player.p.z - mob.p.z) / d * 12, rot = 0 } end
    end
    send('autoplay', 'on')
    run(600)
    check(lines('away from the party') <= 3, 'three times at most for one monster: ' .. lines('away from the party'))
    check(W.out == 0, 'and always in reach')
    done()
end

do -- a weapon skill in the middle of the way: he stands, then goes on (a cast begun on the run is broken in any case)
    local player, mob = turnCamp(MAGES)
    send('autoplay', 'on')
    run(20, function() return drives[2] and drives[2].trip end)
    run(2)
    W.acting = 3
    run(2)
    local at = player:getPos()
    run(8)
    check(drives[2].trip and far(player.p, at) < 0.3, string.format('he stands for it, moved %.1f', far(player.p, at)))
    W.acting = nil
    check(run(25, function() return beside(mob, W.party[4]) > 120 end), 'and goes on after it')
    done()
end

-- the monster stands at a wall or an edge: the ground ends at x 24 (three squares), or all around but toward the mages
do
    local EDGE  = { '###.......', '###.......', '###.......', '###.......', '###.......', '###.......' }
    local function edge(rows)
        local player, mob, c = turnCamp(MAGES, rows, 4, 4)
        player.p.x, c.x      = 28, 28
        mob.p.x              = 25
        for i, at in ipairs(MAGES) do W.party[i + 1].p.x = 28 + at[1] end
        W.last = player:getPos()
        W.walls = function(p) local col, r = math.floor(p.x / 8) + 1, math.floor(-p.z / 8) + 1 return rows[r] and rows[r]:sub(col, col) == '.' end
        return player, mob
    end
    local player, mob = edge(EDGE)
    send('autoplay', 'on')
    run(50)
    check(beside(mob, W.party[4]) > 60 and beside(mob, W.party[4]) < 130 and player.p.x > 24, string.format('a wall behind it: he goes to its side, %.0f degrees', beside(mob, W.party[4])))
    check(W.out == 0, 'and stays in reach')
    done()

    -- a corridor so narrow that there is no place beside it either
    player, mob = edge({ '##########', '##########', '##########', '###.......', '##########', '##########' })
    player.p.z, mob.p.z = -28, -28
    drives[2] = nil
    local map = nil
    send('autoplay', 'on')
    map = drives[2].map
    local clear = map.clear
    map.clear = function(self, from, to, side) return math.abs(to.z + 28) < 1 and math.abs(from.z + 28) < 1 and clear(self, from, to, side) end
    run(50)
    check(W.ran < 3 and mob.hits > 35 and lines('away from the party') == 0, string.format('no room anywhere: he stands as before, ran %.1f, hits %d', W.ran, mob.hits))
    done()

    -- a zone line behind it
    player, mob = turnCamp(MAGES)
    EXITS[100]  = { { 'zt00', mob.p.x - 2, 0, -28, 0, 2, 6, 64 } }
    send('autoplay', 'on')
    run(50)
    check(not W.zoned and mob.hits > 35 and player.p.x > mob.p.x - 1 and beside(mob, W.party[4]) > 45, 'a zone line behind it: not there, but beside it')
    done()
end

do -- monsters that would attack him
    local player, mob = turnCamp(MAGES)
    local other       = monster(1, 1, 'Wasp')
    other.p, other.aggro = { x = mob.p.x - 14, y = 0, z = mob.p.z, rot = 0 }, true
    send('autoplay', 'on')
    local near = far(player.p, other.p)
    run(50, function() near = math.min(near, far(player.p, other.p)) return false end)
    check(near >= 16.5 and mob.hits > 35, string.format('one that would attack him behind it: he goes no nearer, %.1f', near))
    done()

    player, mob   = turnCamp(MAGES)
    other         = monster(1, 1, 'Bee')
    other.p       = { x = mob.p.x - 14, y = 0, z = mob.p.z, rot = 0 }
    send('autoplay', 'on')
    check(run(30, function() return beside(mob, W.party[4]) > 120 end), 'a peaceful one is no reason')
    done()
end

do -- several monsters on him
    local player, mob = turnCamp(MAGES)
    local second      = on(player, 0)
    second.steady     = true
    second.p          = { x = player.p.x - 2, y = 0, z = player.p.z + 2.2, rot = 0 }
    send('autoplay', 'on')
    check(run(40, function() return beside(mob, W.party[4]) > 60 and beside(second, W.party[4]) > 60 end), 'two on him: both look away from the mages')
    run(20)
    W.ran = 0
    run(100)
    check(W.ran < 2, 'and he stands then, ran ' .. W.ran)
    done()

    -- one before him, one behind him: whatever he does, one of them looks at somebody
    player, mob   = turnCamp({ { 11, 0 }, { -14, 0 } })
    second        = on(player, 3)
    second.steady = true
    send('autoplay', 'on')
    run(300)
    check(lines('away from the party') <= 3 and mob.hits + (second.hits or 0) > 250, 'between two of them: no dance')
    done()
end

do -- the monster far out is walked home first, and then turned
    local player, mob, c = turnCamp(MAGES)
    c.x                  = c.x - 14
    for i = 2, 4 do W.party[i].p.x = c.x - 10 end
    send('autoplay', 'on')
    check(run(60, function() return far(mob.p, c) < 4.5 end), 'it comes to the camp spot')
    check(run(60, function() return beside(mob, W.party[2]) > 90 end) and far(mob.p, c) < 6, 'and is turned away there')
    done()
end

do -- no mage, but the camp spot
    local player, mob, c = turnCamp({ { 1, 1 } })
    c.x                  = player.p.x + 1.2
    send('autoplay', 'on')
    check(run(40, function() return beside(mob, { p = c }) > 120 end), 'without mages it looks away from the camp spot')
    done()
end

do -- an error in there costs nothing but the turning
    local player, mob = turnCamp(MAGES)
    W.party[2].getLocalVar = function() error('100% broken') end
    send('autoplay', 'on')
    run(50)
    check(drives[2] and mob.hits > 35 and lines('[autoplay] ERROR') == 1 and lines('%') == 0, 'an error is logged once and the fight goes on')
    done()
end

do -- the switch
    local player = turnCamp(MAGES)
    send('autoplay', '')
    check(saw('away from the party: on'), 'the status says that it is on')
    W.said = {}
    send('autoplay', 'turn off')
    check(saw('away from the party: off') and W.vars.AUTOPLAY_TURN == 1, 'turn off')
    send('autoplay', 'turn on')
    check(W.vars.AUTOPLAY_TURN == 0, 'turn on')
    W.said = {}
    send('autoplay', 'turn left')
    check(saw('turn on | turn off') and W.vars.AUTOPLAY_TURN == 0, 'anything else shows the help')
    done()
end

if real then -- Crawlers' Nest, where Owl camps: monsters in all directions, mages where the camp's casters stand
    local Nav = dofile(root .. '/modules/custom/lua/autoplay_nav.lua')
    local map = Nav.open(real .. '/Crawlers_Nest.nav')
    while not map:index(200) do end
    for _, camp in ipairs({ { x = -75.6, y = -32.3, z = -99.0 }, { x = 88.8, y = -32.1, z = -64.5 } }) do
        local good, tried, out, ticks, idle = 0, 0, 0, 0, 0
        for i = 0, 15 do
            local player, mob, c = turnCamp({})
            W.zoneName, player.zone = 'Crawlers_Nest', 197
            local dir  = i * math.pi / 8
            local function spot(from, turn, yalms)
                local p = map:along(from, { x = from.x + math.cos(turn) * yalms, y = from.y, z = from.z + math.sin(turn) * yalms }, yalms)
                return { x = p.x, y = p.y, z = p.z, rot = 0 }
            end
            player.p     = { x = camp.x, y = camp.y, z = camp.z, rot = 0 }
            c.x, c.y, c.z = camp.x, camp.y, camp.z
            mob.p        = spot(camp, dir, 3)
            W.last       = player:getPos()
            for k = 1, 3 do
                local mage   = ent(1, 16002000 + k, 'Mage', 0, 0)
                mage.zone    = 197
                mage.p       = spot(mob.p, dir + math.pi + (k - 2) * 0.35, 12)
                W.party[k + 1] = mage
            end
            local function seen()
                local n = 0
                for k = 2, 4 do n = n + (far(W.party[k].p, mob.p) > 6 and beside(mob, W.party[k]) < 45 and 1 or 0) end
                return n
            end
            send('autoplay', 'on')
            run(8, function() return (mob.hits or 0) > 0 end)
            if seen() > 0 then
                tried = tried + 1
                run(40)
                good = good + (seen() == 0 and 1 or 0)
            end
            out, idle, ticks = out + W.out, idle + W.idle, ticks + 40
            done()
        end
        realPrint(string.format("  Crawlers' Nest %.0f %.0f: turned away in %d of %d, %.1f s out of reach, %.1f s without a hit in all", camp.x, camp.z, good, tried, out * 0.4, idle * 0.4))
        check(tried > 5 and good >= tried * 0.7 and out == 0, 'at the real camp it works from most sides')
    end
    map:close()
end

if real then -- Yuhtunga Jungle, between two rock walls, where Owl left a monster to the others: it goes from one to the next
    math.randomseed(5)
    local Nav = dofile(root .. '/modules/custom/lua/autoplay_nav.lua')
    local map = Nav.open(real .. '/Yuhtunga_Jungle.nav')
    while not map:index(200) do end
    local idle, ticks, no = 0, 0, 0
    for round = 1, 16 do
        local player = world(OPEN, 1, 1)
        W.zoneName, player.zone = 'Yuhtunga_Jungle', 123
        player.p     = round % 2 == 0 and { x = -126.3, y = 0, z = 390, rot = 0 } or { x = -136, y = 0, z = 386, rot = 0 }
        local c      = { x = player.p.x, y = 0, z = player.p.z, fight = 20 }
        xi.squad.campInfo = function() return c end
        local mob    = monster(1, 1)
        mob.p        = player:getPos()
        mob.tough, mob.sticky, mob.chases, mob.target = true, true, false, player
        local function spot(dir, yalms) -- (a mate stands that far from the monster, or at the wall)
            local p = map:along(mob.p, { x = mob.p.x + math.cos(dir) * yalms, y = 0, z = mob.p.z + math.sin(dir) * yalms }, yalms)
            return { x = p.x, y = 0, z = p.z, rot = 0 }
        end
        for i = 1, 5 do
            local mate   = ent(1, 16002000 + i, 'Mate', 0, 0)
            mate.zone, mate.back = 123, i > 2 and 15 or 2
            mate.p       = spot(math.random() * 6.28, mate.back)
            W.party[i + 1] = mate
        end

        local way, last = {}, nil
        W.each = function()
            if math.random(20) == 1 then mob.target = W.party[math.random(6)] end
            local to = mob.target.p
            if far(mob.p, to) > 3 then
                if not last or far(last, to) > 1 then
                    local search = map:search(mob.p, to, 150)
                    while not search:step(500) do end
                    way, last = search.path or {}, { x = to.x, z = to.z }
                end
                local left = 2
                while way[1] and left > 0.01 do
                    left = left - toward(mob, way[1], left)
                    if far(mob.p, way[1]) < 0.05 then table.remove(way, 1) end
                end
            end
            for i = 2, 6 do
                local mate = W.party[i]
                if mob.target ~= mate and math.abs(far(mate.p, mob.p) - mate.back) > 3 and math.random(5) == 1 then
                    mate.p = spot(math.atan2(mate.p.z - mob.p.z, mate.p.x - mob.p.x) + math.random() - 0.5, mate.back)
                end
            end
        end
        send('autoplay', 'on')
        run(4)
        for _ = 1, 200 do
            tick()
            ticks = ticks + 1
            if not drives[2].target then idle = idle + 1 end
        end
        no = no + (saw('No way') and 1 or 0)
        xi.squad.campInfo = nil
        send('letgo'); run(15)
    end
    check(no == 0, 'he always finds a way to it, not in rounds: ' .. no)
    check(idle < ticks / 50, string.format('and never leaves the party alone with it: %d of %d ticks', idle, ticks))
end

if real then -- Yuhtunga Jungle, the zone line to Kazham, where Owl went over it
    for _, spot in ipairs({ { -242, 540 }, { -240, 533.5 }, { -242, 532 }, { -244, 550 } }) do
        local player = world(OPEN, 1, 1)
        W.zoneName, player.zone = 'Yuhtunga_Jungle', 123
        player.p     = { x = -239, y = -0.2, z = 519, rot = 0 }
        local mate   = ent(1, 16002000, 'Mate', spot[1], spot[2])
        mate.zone    = 123
        W.party[2]   = mate
        W.vars.AUTOPLAY_RANGE = 40
        local mob    = monster(1, 1)
        mob.p        = { x = -239, y = -0.2, z = 523, rot = 0 }
        mob.tough, mob.sticky = true, true
        send('autoplay', 'on')
        run(40, function() return (mob.hits or 0) > 3 end)
        check((mob.hits or 0) > 3, 'Yuhtunga Jungle: it fights')
        mob.target = mate
        run(150)
        check(not W.zoned, string.format('a monster goes to a mate at %d %d: he does not leave for Kazham, not at %s', spot[1], spot[2], tostring(W.zoned)))
        check(#W.said <= 3, 'without many words: ' .. #W.said)
        mob.target, mob.hits = player, 0
        check(run(60, function() return mob.hits > 3 end) and not W.zoned, 'it comes back: he fights it')
        send('letgo'); run(15)
    end
    -- arriving from Kazham, and on at once
    local player = world(OPEN, 1, 1)
    W.zoneName, player.zone, player.p = 'Yuhtunga_Jungle', 123, { x = -241.2, y = -0.1, z = 528.07, rot = 64 }
    local mob    = monster(1, 1)
    mob.p        = { x = -239, y = -0.2, z = 515, rot = 0 }
    send('autoplay', 'on')
    check(run(60, function() return mob.hp <= 0 end) and run(60, function() return far(player.p, { x = -241.2, z = 528.07 }) < 0.5 end) and not W.zoned, 'switched on where one arrives from Kazham')
    send('letgo'); run(15)
end

-----------------------------------
-- nobody left in the range: why he stands, and how to reach the rest (coordinator issue 665)
-----------------------------------
do
    -- (seen in South Gustaberg: the server puts a monster anywhere in its region each time it comes back, so those in the
    -- range get fewer with every kill, until all of them live outside)
    local WIDE = {}
    for i = 1, 8 do WIDE[i] = string.rep('.', 16) end
    local function lines(text)
        local count = 0
        for _, line in ipairs(log) do if line:find(text, 1, true) then count = count + 1 end end
        return count
    end

    local player = world(WIDE, 3, 4)
    local camp   = player:getPos()
    W.vars.AUTOPLAY_RANGE, log = 40, {}
    local mob    = monster(6, 4)
    send('autoplay', 'on')
    check(run(60, function() return mob.hp <= 0 end), 'it kills the one in the range')
    mob.hp, mob.p = 100, F.at(11, 4) -- (64 yalms from the camp)
    W.said = {}
    run(75)
    check(mob.hp == 100 and far(player.p, camp) < 0.4, 'it came back outside the range: he stands at the camp')
    check(lines('had nothing to fight') == 1 and lines('within 40 yalms of the camp no monster. 1 more up to 80 yalms, the nearest at 64') == 1, 'the server log says why, once')
    check(saw('the nearest at 64') and saw('!autoplay range 80') and #W.said == 1, 'and the chat, with what helps')
    run(150)
    check(lines('had nothing to fight') == 2 and #W.said == 1, 'the log again after a minute, the chat not')
    W.said = {}
    send('autoplay', 'range 80')
    check(W.vars.AUTOPLAY_RANGE == 80 and saw('Range 80'), 'a range of 80')
    check(run(120, function() return mob.hp <= 0 end), 'then he goes there')
    check(run(120, function() return far(player.p, camp) < 0.4 end), 'and comes back')
    W.said = {}
    send('autoplay', 'range 81')
    check(W.vars.AUTOPLAY_RANGE == 80 and saw('range 5-80'), 'and no more than that')
    send('letgo'); run(15)

    -- each one that he leaves alone, with the reason
    WIDE[1], WIDE[2] = '......#.#.......', '......###.......' -- (8, 1 is an island)
    player = world(WIDE, 5, 4)
    W.vars.AUTOPLAY_RANGE, log = 40, {}
    monster(4, 4).nm         = true
    monster(4, 5).level      = 50
    monster(5, 5).level      = 51
    monster(6, 5).under      = true
    monster(3, 6).p.y        = 20
    monster(8, 1)
    monster(6, 6).hp         = 0
    local fought             = monster(7, 6)
    fought.target, fought.chases = ent(1, 77, 'Stranger', fought.p.x + 1, fought.p.z), false
    monster(15, 4)
    monster(15, 5).level     = 50
    send('autoplay', 'on')
    run(80)
    W.said = {}
    send('autoplay', '')
    for _, line in ipairs({ 'within 40 yalms of the camp 7 monsters', '2 not of your levels', '1 notorious', '1 under the ground or hidden',
        '1 too far up or down', '1 no way to it', '1 in a fight with somebody else', '1 more up to 80 yalms, the nearest at 80' }) do
        check(saw(line), 'the status says: ' .. line)
        check(lines(line) >= 1, 'the server log says: ' .. line)
    end
    check(not saw('free'), 'none is free')
    check(lines('leaves it: Wild_Rabbit') == 1, 'no way to a monster is in the server log too')
    W.said = {}
    run(300)
    check(not saw('No way to'), 'the chat says it once for a monster')
    send('letgo'); run(15)

    -- waiting for a reason of its own
    player = world(OPEN, 3, 4)
    monster(5, 4)
    W.effects[xi.effect.WEAKNESS], log = true, {}
    send('autoplay', 'on')
    run(60)
    W.said = {}
    send('autoplay', '')
    check(saw('It waits until you are no longer weak') and lines('waits until') == 1, 'weak: it says so')
    check(saw('1 monster, 1 free to fight'), 'and that there is one')
    send('letgo'); run(15)

    xi.squad.campInfo = function() return { fight = 16 } end
    world(OPEN, 3, 4)
    log = {}
    send('autoplay', 'on')
    run(60)
    W.said = {}
    send('autoplay', '')
    check(saw('With a squad camp it pulls nothing') and lines('nothing to fight') == 0, 'at a squad camp the wait is as it should be')
    xi.squad.campInfo = nil
    send('letgo'); run(15)

    for _, line in ipairs(log) do check(not line:find('%%'), 'a percent sign in the log') end
end

-----------------------------------
-- after a kill: straight to the next one, not home first
-----------------------------------
do
    local player    = world(OPEN, 2, 4)
    W.vars.AUTOPLAY_RANGE = 80
    local one, two  = monster(5, 4), monster(9, 4)
    send('autoplay', 'on')
    check(run(60, function() return one.hp <= 0 end), 'the first one')
    local x, back = player.p.x, 0
    local n = run(60, function() back = math.max(back, x - player.p.x) return (two.hits or 0) > 0 end)
    check(n and back < 0.5, 'straight to the next one, yalms back: ' .. back)
    check(n and n * 0.4 < 11, 'in seconds, for 32 yalms: ' .. tostring(n and n * 0.4))
    send('letgo'); run(15)
end

os.remove(file)
print = realPrint
for _, line in ipairs(log) do if line:find('ERROR') and not line:find('100 broken') then failed = failed + 1; print('FAIL: ' .. line) end end
print(string.format('test_autoplay: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
