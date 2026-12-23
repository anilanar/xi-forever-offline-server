-- The squad puller waits for the tank's Provoke (late/zz_provoke_wait.lua, !provokewait). The real squad.lua, v2/party.lua,
-- v2/member.lua and the pull part of bots.lua run together with it, on the stand-ins of test_v2_camp_puller.lua.
--   luajit test_provoke_wait.lua <server>/modules/custom/lua <server>/scripts/globals/gambits.lua
--                                <server>/scripts/enum/job_ability.codegen.lua <server>/sql
arg[0] = arg[0] or string.format('%s/../tests/test_provoke_wait.lua', arg[1])
local here = arg[0]:match('^(.*)[/\\][^/\\]*$') or '.'
local function readAll(name)
    local f = assert(io.open(string.format('%s/%s', here, name), 'rb'))
    local s = f:read('*a'):gsub('\r\n', '\n')
    f:close()
    return s
end

local base   = readAll('test_squad_item_commands.lua')
local prefix = base:sub(1, assert(base:find('\n%-%- =+ give\n'))):gsub('__SQUAD_TEST = {}\n', "rawset(xi, 'squad', {})\n__SQUAD_TEST = {}\n", 1)
local puller = readAll('test_v2_camp_puller.lua')
local _, a   = assert(puller:find('local body = [==[', 1, true))
local b      = assert(puller:find("\nsection('the review of 2026-12-12')", a, true))

local body = [==[

-----------------------------------
-- the stand-ins of this test
-----------------------------------
local clock, commands, override = os.time(), {}, nil
os.time       = function() return clock end
xi.jobAbility = rawget(xi, 'jobAbility') or {}
xi.jobAbility.PROVOKE = 35
xi.module.registerCommand = function(name, c) commands[name] = c end
xi.msg        = { channel = { SYSTEM_3 = 29 } }
GetAbility    = function(id) assert(id == 35); return { getRecastID = function() return 5 end, getRecast = function() return 30 end } end
super         = function() return 'as released' end
Module        = { new = function() return { addOverride = function(_, name, f) assert(name == 'xi.actions.abilities.provoke.onUseAbility'); override = f end } end }
local LATE    = LUA_DIR .. '/../late/zz_provoke_wait.lua'
assert(loadfile(LATE))()
assert(override and commands.provokewait, 'the override and the command')

local TALKED = {}
SQUAD_CAMPX.say = function(_, _, text) TALKED[#TALKED + 1] = text end

local function cmdline(p, line)
    p.printed = {}
    commands.provokewait.onTrigger(p, line)
    return table.concat(p.printed, '\n')
end

-- you (Warrior, party role Tank unless role says otherwise), a Thief that pulls and a White Mage
local PULLER = 6
local function party(more)
    clock = clock + 1000
    more  = more or {}
    TALKED = {}
    local thf, whm = character(WARP, 'Aragorn', PULLER), character(WHMB, 'Gandalf', WHM)
    local members  = { thf, whm }
    if more.mate then members[3] = more.mate end
    local p, c = world(members, WARP)
    p.recast, p.sub, p.subLvl, p.job, p.alive = {}, 0, 0, 1, true
    function p:getMainJob() return self.job end
    function p:getSubJob() return self.sub end
    function p:getSubLvl() return self.subLvl end
    function p:isAlive() return self.alive end
    function p:hasRecast(kind, id) assert(kind == 2); return self.recast[id] == true end
    p.vars.SQUAD_PROLE_ME = more.role or 1
    if not more.off then p.vars.PROVOKE_WAIT = 1 end
    return p, c, thf, whm
end

-- the tank uses it now
local function provoke(who, seconds)
    who.recast[5] = true
    return override(who, nil, nil, { getRecast = function() return seconds or 30 end })
end

-- one look a second, until the puller goes. The seconds it took, nil: it did not go
local function untilPull(p, thf, most, each)
    local st = {}
    for i = 0, most do
        if each then each(i) end
        if turn(p, thf, st) then return i end
        clock = clock + 1
    end
end

section('off by default')
do
    local p, c, thf = party({ off = true })
    provoke(p)
    check(untilPull(p, thf, 1) == 0 and c.waitText == nil, 'not switched on: it pulls as before')
    check(has(cmdline(p, ''), 'Off:'), 'and says so')
end

section('a normal pull')
do
    local p, c, thf = party()
    check(untilPull(p, thf, 1) == 0, 'Provoke is ready: at once')
    p, c, thf = party()
    check(provoke(p) == 'as released', 'the ability does what it did')
    check(not turn(p, thf, {}), 'just used: no pull')
    check(c.waitText == 'waiting for your Provoke (10 seconds left or less)', 'the reason: ' .. tostring(c.waitText))
    check(SQUAD_CAMPX.waitLine(p) == 'squadpanel:campwait|waiting for your Provoke (10 seconds left or less)', 'the menu shows it')
    check(untilPull(p, thf, 60) == 20, '10 seconds left: it goes')
    check(#TALKED == 1, 'said once: ' .. #TALKED)
    check(c.waitText == nil and c.state == 'pulling', 'and the reason is gone')
    -- the next pull, soon after: no line in the chat again
    c.state, c.nextPull = 'idle', 0
    clock = clock + 60
    provoke(p)
    local seen = nil
    check(untilPull(p, thf, 60, function() seen = seen or c.waitText end) == 20 and has(seen, 'your Provoke'), 'the next pull waits too, the menu says so')
    check(#TALKED == 1, 'the chat stays quiet: ' .. #TALKED)
    clock = clock + 700
    c.state, c.nextPull = 'idle', 0
    provoke(p)
    untilPull(p, thf, 60)
    check(#TALKED == 2, 'said again after ten minutes: ' .. #TALKED)
end

section('the seconds')
do
    for _, case in ipairs({ { '0', 30, 'waiting for your Provoke (ready)' }, { '5', 25 }, { '29', 1 } }) do
        local p, c, thf = party({ off = true })
        cmdline(p, case[1])
        check(p.vars.PROVOKE_WAIT == 1 and p.vars.PROVOKE_WAIT_SECS == tonumber(case[1]) + 1, case[1] .. ': switches it on and is kept on the character')
        provoke(p)
        turn(p, thf, {})
        check(case[3] == nil or c.waitText == case[3], case[1] .. ': ' .. tostring(c.waitText))
        local took = untilPull(p, thf, 60, function(i) if i >= 30 then p.recast[5] = nil end end)
        check(took == case[2], case[1] .. ': the pull after ' .. tostring(took))
    end
    -- the real recast (merits, gear), as the server says it
    local p, _, thf = party()
    provoke(p, 20)
    check(untilPull(p, thf, 60) == 10, 'a recast of 20 seconds: after 10')
    -- it is ready before the count ends
    p, _, thf = party()
    provoke(p)
    check(untilPull(p, thf, 60, function(i) if i == 6 then p.recast[5] = nil end end) == 6, 'ready early: at once')
    -- nobody saw the use
    p, _, thf = party()
    p.recast[5] = true
    check(untilPull(p, thf, 60) == 20, 'a use that was not seen counts from when it is noticed')
end

section('the early pull (Next pull at)')
for _, ready in ipairs({ true, false }) do
    local p, c, thf, whm = party()
    p.vars.SQUAD_PULL_AT_HP = 40
    local foe = monster(60, 'Goblin Smithy', 5, whm)
    foe.hpp, thf.target, whm.target, FOES, c.state = 30, foe, foe, { foe }, 'fighting'
    if not ready then provoke(p) end
    check(turn(p, thf, {}) == ready, ready and 'ready: it goes' or 'not ready: it stays')
    if not ready then
        check(has(c.waitText, 'your Provoke'), 'the reason: ' .. tostring(c.waitText))
        check(untilPull(p, thf, 60) == 20, 'then it goes')
    end
end

section('nobody to wait for: pulls go on')
for _, case in ipairs({
    { 'no tank', function(p) p.vars.SQUAD_PROLE_ME = 2 end },
    { 'the tank has no Provoke', function(p) p.job = 7 end },
    { 'a sub job too young for it', function(p) p.job, p.sub, p.subLvl = 7, 1, 4 end },
    { 'the tank is dead', function(p) p.alive = false end },
    { 'the tank is away from the camp', function(p) function p:getPos() return { x = 80, y = 0, z = 0, rot = 0 } end end },
}) do
    local p, _, thf = party()
    provoke(p)
    case[2](p)
    local ok, go = pcall(untilPull, p, thf, 8)
    check(ok and go ~= nil and go <= 7, case[1] .. ': ' .. tostring(go))
end

do -- the sub job, a mate, two tanks
    local p, c, thf = party()
    p.job, p.sub, p.subLvl = 7, 1, 37
    provoke(p)
    check(not turn(p, thf, {}), 'Provoke from the sub job counts')

    local gimli = character(BRDB, 'Gimli', 1)
    gimli.vars.SQUAD_ROLE = 1
    p, c, thf = party({ role = 2, mate = gimli })
    provoke(gimli)
    check(not turn(p, thf, {}) and has(c.waitText, "waiting for Gimli's Provoke"), 'a mate is the tank: ' .. tostring(c.waitText))
    check(untilPull(p, thf, 60) == 20, 'and then it goes')

    gimli = character(BRDB, 'Gimli', 1)
    gimli.vars.SQUAD_ROLE = 17
    p, c, thf = party({ mate = gimli })
    provoke(p)
    check(turn(p, thf, {}), 'two tanks, one is ready: enough')

    -- a Trust keeps its recasts under the ability id
    gimli = character(BRDB, 'Gimli', 1)
    gimli.vars.SQUAD_ROLE, gimli.recast[35] = 1, true
    function gimli:getObjType() return xi.objType.TRUST end
    function gimli:getPacketName() return 'Gimli' end
    p, c, thf = party({ role = 2, mate = gimli })
    c.nextPull = 0
    check(not SQUAD_CAMPX.ready(p, c, thf, {}, clock) and has(c.waitText, "Gimli's Provoke"), 'a Trust: ' .. tostring(c.waitText))
end

section('never for good')
do
    local p, _, thf = party()
    cmdline(p, '0')
    p.recast[5] = true
    check(untilPull(p, thf, 100) == 45, 'a Provoke that never gets ready: after 45 seconds')
    -- somebody else is waited for first
    local c, whm
    p, c, thf, whm = party()
    provoke(p)
    whm.hpp = 20
    turn(p, thf, {})
    check(has(c.waitText, 'Gandalf'), 'the usual waits come first: ' .. tostring(c.waitText))
    -- an error in the file
    p, c, thf = party()
    provoke(p)
    local real = GetAbility
    GetAbility = function() error('100% broken') end
    LOG = LOG or {}
    local n = #LOG
    check(untilPull(p, thf, 1) == 0, 'an error: it pulls as before')
    check(has(table.concat(LOG, '\n', n + 1), '[provokewait] ERROR') and not table.concat(LOG, '\n', n + 1):find('100%% broken'), 'and the log says so, without a percent sign')
    GetAbility = real
end

section('an ordered pull')
do
    local p, c, thf = party()
    provoke(p)
    function pullable:getZoneID() return 116 end
    c.order = { mob = pullable, puller = thf:getID(), at = clock }
    check(xi.squad.campNextPull(p, thf, false) == pullable, 'it does not wait')
end

section('!provokewait')
do
    local p = party({ off = true })
    check(has(cmdline(p, 'on'), 'On: the puller goes when the tank\'s Provoke is ready or has 10 seconds left or less. Testcharone: ready.'), p.printed[1])
    provoke(p)
    clock = clock + 5
    check(has(cmdline(p, ''), 'Testcharone: 25 seconds left.'), p.printed[1])
    check(has(cmdline(p, '0'), 'Provoke is ready. '), p.printed[1])
    check(has(cmdline(p, 'on'), 'Provoke is ready. '), 'on keeps the seconds')
    check(has(cmdline(p, 'off'), 'Off:') and p.vars.PROVOKE_WAIT == 0, 'off')
    for _, line in ipairs({ '30', '-1', 'often', '5x' }) do
        check(has(cmdline(p, line), '!provokewait on | off | 0-29') and p.vars.PROVOKE_WAIT == 0 and p.vars.PROVOKE_WAIT_SECS == 1, line .. ': the usage, nothing changes')
    end

    p.vars.SQUAD_PROLE_ME = 2
    check(has(cmdline(p, 'on'), 'No tank with Provoke here now'), p.printed[1])
    check(not has(table.concat(p.printed), '%'), 'no percent sign')
end

section('loaded a second time')
do
    local first = SQUAD_CAMPX.readyFirst
    assert(loadfile(LATE))()
    local p, _, thf = party()
    provoke(p)
    check(SQUAD_CAMPX.readyFirst == first and untilPull(p, thf, 60) == 20, 'it asks once')
end
end

io.write(string.format('\ntest_provoke_wait: %d passed, %d failed\n', passed, failed))
os.exit(failed == 0 and 0 or 1)
]==]

local chunk, err = (loadstring or load)(prefix .. puller:sub(a + 1, b) .. body, '=test_provoke_wait')
assert(chunk, err)
chunk()
