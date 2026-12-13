-----------------------------------
-- Squadmates V2 (2026-12-13, Discord blitz and Ryenoh: "Squadmates are just super far back after you run a distance"): keeping up
-- with the player.
--
-- A bot runs at its own walking pace (bots.cpp stepMovement), so each yalm it lost - a cast, a blocked place behind you, a slow
-- moment of the server - stayed lost until you stopped, and your Flee or movement gear was never matched. A Classic mate runs
-- faster than you to catch up, and is put beside you 30 yalms away (CTrustController WarpDistance).
--   * While it follows you it has your pace, and runs faster the further behind it is.
--   * More than 30 yalms behind for a few seconds in the same area, out of a fight: it is put behind you.
--   * (Discord Jaymz) You dropped off a ledge and it stands still up there: a bot's route never takes a drop (bots.cpp planPath,
--     AvoidLinks::Yes; a Classic mate's does), so it is put behind you as well. Once per place you stand.
-- Not at a camp, on an errand, in its own fight, while it rests, or while something holds or slows it.
-- The pace is the mod MOVE_SPEED_OVERRIDE (what !speed sets); no bot has it from anything else, so one left over is always ours.
-----------------------------------
xi = xi or {}
xi.v2 = xi.v2 or {}
xi.v2.pace = xi.v2.pace or {}
local P = xi.v2.pace

P.STEPS   = { { 25, 2.0 }, { 15, 1.6 }, { 8, 1.25 } } -- { further behind than this (yalms), times your pace }
P.PLACE   = 30  -- yalms
P.PLACE_S = 3   -- seconds that far away before it is put behind you
P.STUCK   = 20  -- yalms: standing still this far behind is stuck (further than any place in the line behind you)
P.LEVEL   = 2   -- yalms up or down: on another level than you
P.STUCK_S = 4   -- seconds
P.MAX     = 255 -- (the engine's own top speed)

local function clear(bot, st)
    if bot:getMod(xi.mod.MOVE_SPEED_OVERRIDE) ~= 0 then
        bot:setMod(xi.mod.MOVE_SPEED_OVERRIDE, 0)
    end

    st.farSince, st.stuckSince = nil, nil
end

local function factor(far)
    for _, step in ipairs(P.STEPS) do
        if far > step[1] then
            return step[2]
        end
    end

    return 1
end

-- behind you, each a little to its own side, on the walking map and not through a wall
local function place(bot, st, leader)
    local pos     = leader:getPos()
    local heading = -pos.rot * 2 * math.pi / 256
    local dx, dz  = math.cos(heading), math.sin(heading)
    local side    = (bot:getID() % 3 - 1) * 1.5
    local x, z    = pos.x - dx * 3 - dz * side, pos.z - dz * 3 + dx * side

    BotStop(bot:getID())
    if xi.navguard then
        xi.navguard.setPos(bot, x, pos.y, z, pos.rot, nil, pos)
        xi.navguard.forget(bot)
    else
        bot:setPos(x, pos.y, z, pos.rot)
    end

    st.farSince, st.stuckSince = nil, nil
end

-- it stands still and has not come to you: too far for its place in the line, or on another level with no straight way between
local function stuck(bot, st, leader, far)
    if far < 4 or BotIsMoving(bot:getID()) then
        return false
    end

    local me, you = bot:getPos(), leader:getPos()
    if st.stuckFrom and (you.x - st.stuckFrom.x) ^ 2 + (you.z - st.stuckFrom.z) ^ 2 < 5 * 5 then
        return false -- (it was put here already)
    end

    return far > P.STUCK or
        (math.abs(me.y - you.y) >= P.LEVEL and xi.navguard ~= nil and xi.navguard.segClear(bot, me, you) == false)
end

-- one turn of a living bot (bots.lua think). follows: it is meant to run after leader now (not at a camp, hunting, told to stay)
function P.tick(bot, st, leader, follows)
    if
        not follows or not leader or leader:getZoneID() ~= bot:getZoneID() or leader:inMogHouse() or leader:isDead() or
        st.resting or (st.requestUntil or 0) > os.time() or bot:isEngaged() or
        bot:hasStatusEffect(xi.effect.MOUNTED) or -- (riding has its own pace)
        bot:getBaseSpeed() == 0 or bot:getMod(xi.mod.MOVE_SPEED_WEIGHT_PENALTY) > 0 -- (bound, Gravity, Curse)
    then
        clear(bot, st)
        return
    end

    if bot:getMod(xi.mod.MOVE_SPEED_OVERRIDE) == 0 then
        st.ownPace = bot:getSpeed()
    end

    local yours = leader:getSpeed()
    if leader:hasStatusEffect(xi.effect.MOUNTED) then
        yours = yours * 2 -- (a rider's speed is sent at half its pace)
    end

    local far  = bot:checkDistance(leader)
    local own  = st.ownPace or bot:getBaseSpeed()
    local want = math.min(P.MAX, math.floor(math.max(own, yours) * factor(far)))
    want       = want > own and want or 0
    if bot:getMod(xi.mod.MOVE_SPEED_OVERRIDE) ~= want then
        bot:setMod(xi.mod.MOVE_SPEED_OVERRIDE, want)
    end

    if leader:isEngaged() or leader:isInEvent() or xi.bots.isCasting(bot) then
        st.farSince, st.stuckSince = nil, nil
        return
    end

    local now = os.time()
    st.farSince   = far > P.PLACE and (st.farSince or now) or nil
    st.stuckSince = stuck(bot, st, leader, far) and (st.stuckSince or now) or nil
    if st.stuckSince and now - st.stuckSince >= P.STUCK_S then
        st.stuckFrom = leader:getPos()
        place(bot, st, leader)
    elseif st.farSince and now - st.farSince >= P.PLACE_S then
        place(bot, st, leader)
    end
end
return P
