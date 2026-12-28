-- (Squadmates V2, 2026-12-12, Discord blitz) the characters in your party enter a battlefield with you: custom/v2/arena.lua against
-- a small stand-in of the battlefield engine (battlefield_handler.cpp RegisterBattlefield, battlefield.cpp InsertEntity,
-- battlefield.lua: the party's clearance at registration, taken from who is outside when the fight begins).
--   luajit test_v2_arena.lua <server root>
local ROOT = assert(arg[1], 'usage: test_v2_arena.lua <server root>')
local passed, failed = 0, 0
local function check(c, l) if c then passed = passed + 1 else failed = failed + 1; io.write('FAIL: ', l, '\n') end end

xi = { effect = { BATTLEFIELD = 254 }, battlefield = { status = { OPEN = 0, LOCKED = 1, WON = 2, LOST = 3 },
    returnCode = { WAIT = 1, CUTSCENE = 2, REQS_NOT_MET = 4, BATTLEFIELD_FULL = 5, LOCKED = 6 }, contents = { [7] = { maxPlayers = 6 }, [8] = { maxPlayers = 3 } } } }
local BOTS, ALL, BFS = {}, {}, {}
function BotIsBot(id) return BOTS[id] == true end
function BotStop(id) ALL[id].stops = ALL[id].stops + 1 end
function BotAttackOff(id) ALL[id].engaged = false end

local function battlefield(id, area, max, initiator)
    local b = { id = id, area = area, max = max, status = 0, inside = {}, registered = {} }
    function b:getID() return self.id end
    function b:getArea() return self.area end
    function b:getStatus() return self.status end
    function b:getMaxParticipants() return self.max end
    function b:getPlayerCount() local n = 0; for _ in pairs(self.inside) do n = n + 1 end return n end
    function b:getInitiator() return initiator.id, initiator.name end
    BFS[#BFS + 1] = b
    return b
end

local party
local function char(id, name, bot)
    local c = { id = id, name = name, zone = 144, x = 0, said = {}, stops = 0 }
    BOTS[id], ALL[id] = bot or nil, c
    function c:getID() return self.id end
    function c:getName() return self.name end
    function c:getZoneID() return self.zone end
    function c:getAlliance() return party end
    function c:getBattlefield() return self.bf end
    function c:isInEvent() return self.event == true end
    function c:isEngaged() return self.engaged == true end
    function c:checkDistance(o) return math.abs(self.x - o.x) end
    function c:getPos() return { x = self.x, y = 0, z = 0, rot = 0 } end
    function c:setPos(x) self.x = x end
    function c:printToPlayer(s) self.said[#self.said + 1] = s end
    function c:getStatusEffect() return self.effect end
    function c:hasStatusEffect() return self.effect ~= nil end
    function c:copyStatusEffect(e) self.effect = e end
    function c:delStatusEffectSilent() self.effect = nil end
    function c:registerBattlefield(bid, area, initiator, content)
        if self.bf then return 1 end
        for _, b in ipairs(BFS) do
            if self.effect == b and b.id == bid and b:getInitiator() == initiator and content == xi.battlefield.contents[bid] then
                if b.status ~= 0 then return 6 end
                if b:getPlayerCount() >= b.max then return 5 end
                b.registered[self.id] = true
                return 2
            end
        end
        return 4
    end
    function c:enterBattlefield()
        for _, b in ipairs(BFS) do
            if self.effect == b and b.registered[self.id] and b:getPlayerCount() < b.max then
                b.inside[self.id], self.bf = true, b
                return true
            end
        end
        return false
    end
    function c:setEnteredBattlefield(v) self.entered = v end
    function c:leaveBattlefield()
        if self.bf then self.bf.inside[self.id] = nil end
        self.bf, self.effect, self.entered = nil, nil, nil
        return true
    end
    return c
end

-- (custom/v2/pace.lua: a free place beside the leader; here the spot next to it)
xi.v2 = xi.v2 or {}
xi.v2.pace = { beside = function(bot, leader) local pos = leader:getPos() return pos.x + 1, pos.y, pos.z + 1 end }
local AR = assert(loadfile(ROOT .. '/modules/custom/v2/arena.lua'))()

-- you register at the circle: the whole party gets the clearance, you are inside and watch the cutscene
local function register(you, id, max)
    BFS = {}
    local b = battlefield(id, 1, max, you)
    for _, m in pairs(party) do m.effect = b; b.registered[m.id] = true end
    you:enterBattlefield()
    you.event = true
    return b
end
local function begin(b) -- (the first monster is hit)
    b.status = 1
    for _, m in pairs(party) do if not m.bf then m.effect = nil end end
end

-- ---------------------------------------------------------------- in, the fight, out
local you, a, b1 = char(5, 'You'), char(16000001, 'Aki', true), char(16000002, 'Bo', true)
party = { you, a, b1 }
local sa, sb = {}, {}
check(AR.tick(a, sa, you) == false and AR.closed(you) == nil, 'no battlefield: nothing')
local bf = register(you, 7, 6)
a.engaged = true
check(AR.tick(a, sa, you) == true and a.bf == bf and a.entered == true, 'it enters while you watch the cutscene')
check(a.engaged == false and a.x == 0, 'and stands still until you are done')
check(AR.tick(b1, sb, you) == true and bf:getPlayerCount() == 3, 'so does the next one; each takes a place')
you.event, you.x = false, 200
check(AR.tick(a, sa, you) == false and a.x == 201, 'you are in: it is put beside you, and goes on as usual')
you.x = 230
check(AR.tick(a, sa, you) == false and a.x == 201, 'in the arena it walks itself')
begin(bf)
check(a.effect ~= nil and a.effect == you.effect and b1.effect == you.effect, 'the fight begins: it keeps the same clearance as you (attacks, cures)')
AR.tick(b1, sb, you)
you.event = true
check(AR.tick(a, sa, you) == true, 'a cutscene between two phases: it waits')
you.event, you.x = false, 400
AR.tick(a, sa, you)
check(a.x == 401, 'the next phase in another room: beside you')
you:leaveBattlefield(1)
you.event = true
check(AR.tick(a, sa, you) == true and a.bf == nil and a.effect == nil and a.x == 401, 'you leave: it leaves')
you.event, you.x = false, 0
check(AR.tick(a, sa, you) == false and a.x == 1, 'and is put beside you at the circle')
b1:leaveBattlefield(1) -- (the server took it out: won, lost, time up)
check(AR.tick(b1, sb, you) == false and b1.x == 1, 'taken out by the server: beside you too')
check(#you.said == 0, 'nothing to tell')

-- ---------------------------------------------------------------- no room, a real player first
local friend = char(6, 'Friend')
party = { you, friend, a, b1 }
sa, sb = {}, {}
for _, m in ipairs({ a, b1 }) do m.x = 0 end
bf = register(you, 8, 3)
check(AR.room(you, bf) == 1, 'a fight for 3, you in, a friend still at the circle: one place for a bot')
AR.tick(a, sa, you)
check(a.bf == bf and AR.closed(you) == 'full', 'one enters, then it is full')
check(AR.tick(b1, sb, you) == true and b1.bf == nil and #you.said == 1 and you.said[1]:find('Bo waits outside', 1, true) ~= nil, 'the next one waits outside and you are told')
you.event, you.x = false, 200
AR.tick(b1, sb, you)
check(b1.x == 0 and #you.said == 1, 'it stays there; told once')
friend:enterBattlefield()
check(friend.bf == bf, 'your friend has the place that was kept')
begin(bf)
check(AR.closed(you) == 'begun' and AR.tick(b1, sb, you) == true and #you.said == 1, 'begun: closed, not told again')
for _, m in ipairs({ you, friend }) do m:leaveBattlefield(1) end
you.x = 0
check(AR.tick(b1, sb, you) == false and sb.arenaTold == nil, 'you are out: it is with you again')
AR.tick(a, sa, you)

-- ---------------------------------------------------------------- left-over clearance; late; other ways out
party = { you, a }
sa = {}
bf = register(you, 7, 6)
you.event = false
a.effect = { old = true }
check(AR.tick(a, sa, you) == false and a.bf == bf, 'clearance from an earlier fight is replaced')
a:leaveBattlefield(1)
sa = {}
check(AR.tick(a, sa, you) == false and a.bf == bf, 'one called after you went in, before the fight: it enters without clearance of its own')
begin(bf)
a:leaveBattlefield(1)
sa = {}
check(AR.tick(a, sa, you) == true and a.bf == nil, 'after the fight began nobody comes in')
bf.status, sa = 0, {}
AR.tick(a, sa, you)
you.zone = 1
you:leaveBattlefield(1)
check(AR.tick(a, sa, you) == false and a.bf == nil, 'you warp out: it leaves the battlefield and follows')
you.zone = 144
bf = register(you, 7, 6)
sa = {}
AR.tick(a, sa, you)
check(AR.tick(a, sa, nil) == false and a.bf == nil, 'you log out: it leaves')
bf = register(you, 7, 6)
a.bf = bf
check(AR.tick(a, { bf = {} }, nil) == false and a.bf == bf, 'a bot party\'s own run is left alone')

-- The engine may still have the membership when a new brain starts.
do
    local owner, mate = char(75, 'Leader'), char(16000030, 'Mate', true)
    party = { owner, mate }
    register(owner, 7, 6)
    owner.event, owner.x, mate.x = false, 200, 200
    mate:enterBattlefield()
    local state = {}
    check(AR.tick(mate, state, owner) == false and mate.x == 200, 'resuming inside does not move a nearby member')
    mate:leaveBattlefield(1)
    owner:leaveBattlefield(1)
    owner.event, owner.x = true, 0
    check(AR.tick(mate, state, owner) == true and mate.x == 200, 'a resumed member waits through the exit cutscene')
    owner.event = false
    check(AR.tick(mate, state, owner) == false and mate.x == 1, 'after engine removal it rejoins at the circle')
    register(owner, 7, 6)
    mate:enterBattlefield()
    mate.x, owner.event = 200, false
    owner:leaveBattlefield(1)
    check(AR.tick(mate, {}, owner) == false and mate.bf == nil and mate.x == 1, 'the first tick can itself be the exit')
end

print(string.format('test_v2_arena: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
