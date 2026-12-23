-----------------------------------
-- The squad puller waits for the tank's Provoke (written for Anil, 2026-12-23, coordinator issue 241). Off until you switch it on.
--   !provokewait on        hold the next pull until the tank's Provoke is ready, or nearly
--   !provokewait 10        the same, and "nearly" is so many seconds left (0 to 29; 10 as it begins). 0: only when it is ready
--   !provokewait off       pulls go as before
--   !provokewait           what is set, and how long the tank's Provoke still takes
-- The tank is whoever has the party role Tank (Gambits, or !squad partyrole): you or a mate. With several, one is enough. It holds
-- for normal pulls and for the early ones (!squad camp pullat). While it waits, the camp says so where it always says what the
-- puller waits for.
-- Pulls go on as before when there is no tank, or none that is alive, at the camp and has Provoke, and after MOST_WAIT seconds in
-- any case. A pull that you order yourself does not wait.
--
-- How: squad.lua asks SQUAD_CAMPX.ready before each pull, and this file asks one more question after it. A script can only see
-- whether an ability is ready, not the seconds left. But when it is used, the server says how long it will take, so they are
-- counted from there. A use that was not seen (before a restart, or while paralyzed) counts as begun when it is first noticed.
-- Lives in modules/custom/late so server updates keep it. Delete this file (and restart) to remove it.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('zz_provoke_wait')

local ON_VAR     = 'PROVOKE_WAIT'      -- char var: 1 = on
local SECS_VAR   = 'PROVOKE_WAIT_SECS' -- char var: the seconds and 1, so that 0 seconds is not "never set"
local SECS       = 10                  -- the puller needs time to run out and back
local MOST_SECS  = 29
local LEVEL      = 5                   -- Warriors learn Provoke then
local AWAY       = 50                  -- yalms from the camp: a tank further away does not count
local MOST_WAIT  = 45                  -- seconds for one pull. Provoke takes 30, so this only ends a wait that went wrong
local SAME_WAIT  = 15                  -- seconds without a question: the next one is about another pull
local SAID_EVERY = 600                 -- seconds between two lines in the chat; the menu always shows it
local KEY        = 'provoke'

local used    = {} -- [entity id] = when its Provoke is ready again
local said    = {} -- [char id] = when the chat last said it
local errorAt = 0

local function say(player, ...)
    player:printToPlayer(string.format('[Provoke wait] %s', string.format(...)), xi.msg.channel.SYSTEM_3)
end

local function secsOf(player)
    local value = player:getCharVar(SECS_VAR)
    return value > 0 and value - 1 or SECS
end

-----------------------------------
-- the tank and its Provoke
-----------------------------------
local function isTank(player, member)
    local jobs = require('modules/custom/lua/squad_jobs')
    local role = member:getLocalVar('SQUAD_ROLE')
    if member:getID() == player:getID() then
        role = player:getCharVar(jobs.roleVar(nil)) -- (the copy on the character comes with the first mate that is called)
    end

    return jobs.hasBit(jobs.rolesMask(role, member:getMainJob()), 1)
end

local function hasProvoke(member)
    return member:getMainJob() == xi.job.WAR and member:getMainLvl() >= LEVEL or
        member:getSubJob() == xi.job.WAR and member:getSubLvl() >= LEVEL
end

-- the seconds until this one can provoke, 0 when it can now
local function secondsLeft(member, now)
    local ability = GetAbility(xi.jobAbility.PROVOKE)
    local id      = member:getID()
    -- (a Trust mate keeps its recasts by the ability, everybody else by the recast group)
    local group   = member:getObjType() == xi.objType.TRUST and xi.jobAbility.PROVOKE or ability:getRecastID()
    if not member:hasRecast(xi.recast.ABILITY, group) then
        used[id] = nil
        return 0
    end

    if not used[id] or now > used[id] + 2 then
        used[id] = now + ability:getRecast()
    end

    return math.max(1, used[id] - now)
end

-- the tank whose Provoke is ready first, and the seconds until then. nil: nobody to wait for. camp (optional): it must be there
local function tankOf(player, camp, now)
    local best, left = nil, math.huge
    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if
            member:getZoneID() == player:getZoneID() and
            member:isAlive() and
            isTank(player, member) and
            hasProvoke(member)
        then
            local p    = member:getPos()
            local away = camp and math.sqrt((p.x - camp.x) ^ 2 + (p.z - camp.z) ^ 2) or 0
            local secs = away <= AWAY and secondsLeft(member, now) or math.huge
            if secs < left then
                best, left = member, secs
            end
        end
    end

    return best, left
end

-- the server just used it: that is the moment from which the seconds count
m:addOverride('xi.actions.abilities.provoke.onUseAbility', function(user, target, ability, action)
    pcall(function()
        used[user:getID()] = os.time() + action:getRecast()
    end)

    return super(user, target, ability, action)
end)

-----------------------------------
-- before a pull
-----------------------------------
-- must this pull wait? Then the camp says for whom
local function holds(player, c, puller, now)
    if player:getCharVar(ON_VAR) ~= 1 then
        return false
    end

    local secs       = secsOf(player)
    local tank, left = tankOf(player, c, now)
    if not tank or left <= secs then
        c.provokeWait = nil
        return false
    end

    local wait = c.provokeWait
    if not wait or now - wait.asked > SAME_WAIT then
        wait          = { since = now }
        c.provokeWait = wait
    end

    wait.asked = now
    if now - wait.since >= MOST_WAIT then
        return false
    end

    local id = player:getID()
    if c.waitKey ~= KEY then
        if now - (said[id] or -math.huge) < SAID_EVERY then
            c.waitKey, c.waitSaidAt = KEY, now -- (as if said: the menu shows it, the chat stays quiet)
        else
            said[id] = now
        end
    end

    local whose = tank:getID() == id and 'your' or string.format('%s\'s', SQUAD_CAMPX.nameOf(tank))
    local goal  = secs > 0 and string.format('%d seconds left or less', secs) or 'ready'
    SQUAD_CAMPX.wait(player, c, puller, KEY, string.format('waiting for %s Provoke (%s)', whose, goal))
    c.nextPull = math.max(c.nextPull or 0, now + 1)
    return true
end

if type(rawget(_G, 'SQUAD_CAMPX')) == 'table' and type(SQUAD_CAMPX.ready) == 'function' then
    if SQUAD_CAMPX.ready ~= SQUAD_CAMPX.readyAndProvoke then -- (loaded a second time, it must not ask twice)
        SQUAD_CAMPX.readyFirst = SQUAD_CAMPX.ready
    end

    local first = SQUAD_CAMPX.readyFirst
    SQUAD_CAMPX.readyAndProvoke = function(player, c, puller, trusts, now)
        if not first(player, c, puller, trusts, now) then
            return false
        end

        local ok, hold = pcall(holds, player, c, puller, now)
        if not ok and now >= errorAt then
            errorAt = now + 60
            print(string.format('[provokewait] ERROR %s', (tostring(hold):gsub('%%', ''))))
        end

        return not (ok and hold)
    end

    SQUAD_CAMPX.ready = SQUAD_CAMPX.readyAndProvoke
else
    print('[provokewait] squad.lua has no SQUAD_CAMPX.ready any more: the puller does not wait for Provoke')
end

-----------------------------------
-- !provokewait
-----------------------------------
local function status(player)
    if player:getCharVar(ON_VAR) ~= 1 then
        return say(player, 'Off: the puller does not wait for Provoke. (!provokewait on | off | 0-%d)', MOST_SECS)
    end

    local secs       = secsOf(player)
    local tank, left = tankOf(player, nil, os.time())
    local goal       = secs > 0 and string.format('ready or has %d seconds left or less', secs) or 'ready'
    local who        = 'No tank with Provoke here now, so pulls go on.'
    if tank then
        who = string.format('%s: %s.', SQUAD_CAMPX.nameOf(tank), left > 0 and string.format('%d seconds left', left) or 'ready')
    end

    say(player, 'On: the puller goes when the tank\'s Provoke is %s. %s (!provokewait on | off | 0-%d)', goal, who, MOST_SECS)
end

xi.module.registerCommand('provokewait',
{
    cmdprops  = { permission = 0, parameters = 's' },
    onTrigger = function(player, line)
        local word = string.lower(line or ''):match('^%s*(%w*)')
        local secs = word:match('^%d+$') and tonumber(word)
        if secs and secs <= MOST_SECS then
            player:setCharVar(SECS_VAR, secs + 1)
            player:setCharVar(ON_VAR, 1)
        elseif word == 'on' then
            player:setCharVar(ON_VAR, 1)
        elseif word == 'off' then
            player:setCharVar(ON_VAR, 0)
        elseif word ~= '' then
            return say(player, '!provokewait on | off | 0-%d (the seconds of Provoke that may be left)', MOST_SECS)
        end

        status(player)
    end,
})

return m
