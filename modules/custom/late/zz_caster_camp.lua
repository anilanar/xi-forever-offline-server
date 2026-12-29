-----------------------------------
-- Your squad's casters keep the fight at the squad camp (coordinator issue 241, 2026-12-23).
--
-- As released (lua/bots.lua, xi.bots.casterTurn and casterSpot) a caster with a monster on it stands still where it is, and
-- as soon as the monster is off it, it walks out to its full range from the monster's new place, away from it. Nothing asks for
-- the camp, so each change of hate can move the fight further out. With a squad camp on (!squad camp):
--   * a monster comes for a caster: it walks to the camp spot, or to the tank when that one stands near it, and the monster comes
--     along. There it stands and casts, and it stays for a few seconds after the monster has left it.
--   * its place in a fight: of the places that are far enough from the monster, the one nearest to the camp spot, and one within
--     the engage distance of the camp when there is one. When it cannot see the monster from where it stands (a pillar; the server
--     asks since v0.5.8), only places that see it count, and it never comes in from outside to a place that does not. The same for
--     a White Mage and the one the monster is on: only places where its cures reach (the server asks since v0.5.10).
-- Nothing changes without a camp, for a player with plans (alliance_stand.lua places those), for invited bot players and for the
-- world's bots. Only for squad mates that are characters (New), the map server places the Classic ones itself.
-- Lives in modules/custom/late so server updates keep it. Delete this file (and restart) to undo it.
-----------------------------------
local START      = 4.5 -- yalms from where it is to stand: further away than that it walks (as xi.bots.CAMP_TANK.DEAD_ZONE)
local THERE      = 2   -- yalms: it is there
local TANK_NEAR  = 6   -- yalms from the camp spot: a tank that stands so near is the place to go
local GIVE_UP    = 15  -- seconds that a walk may take
local RETRY      = 10  -- seconds after a walk that led nowhere
local EVERY      = 3   -- seconds between two orders to walk
local STAY       = 5   -- seconds that it stays at the camp after the monster has left it
local LOW_HPP    = 40  -- somebody has less health: first the time for a cure,
local CURE_SECS  = 4   -- so many seconds at most
local CURE_REACH = 20  -- yalms
local CURE_MP    = 8
local CURERS     = { [3] = true, [5] = true, [20] = true } -- White Mage, Red Mage, Scholar

local errorAt = 0

local function dist(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

-- the squad camp of the player whose squad mate this is, and the player
local function campOf(bot)
    local mate, owner = xi.v2.member.cardOf(bot)
    local player      = mate and owner and GetPlayerByID(owner) or nil
    if not player or player:getZoneID() ~= bot:getZoneID() then
        return nil
    end

    local camp = xi.squad.campInfo(player)
    if
        not camp or
        not camp.x or
        camp.state == 'pulling' and camp.pullerBot == bot:getID()
    then
        return nil
    end

    return camp, player
end

-- the nearest monster that is on it
local function foeOf(bot, target)
    local id, at     = bot:getID(), bot:getPos()
    local best, near = nil, math.huge
    local function look(mob)
        local on = mob:isAlive() and mob:isEngaged() and mob:getTarget() or nil
        if on and on:getID() == id and dist(at, mob:getPos()) < near then
            best, near = mob, dist(at, mob:getPos())
        end
    end

    look(target)
    for _, mob in ipairs(bot:getNotorietyList()) do
        look(mob)
    end

    return best
end

-- where it takes the monster: to the tank near the camp spot, else to the spot itself
local function goalOf(bot, camp, player)
    for _, member in pairs(player:getPartyWithTrusts()) do
        local role = member:getID() == player:getID() and player:getCharVar('SQUAD_PROLE_ME') or member:getLocalVar('SQUAD_ROLE')
        if
            member:getID() ~= bot:getID() and
            (role == 1 or (role > 16 and role <= 47 and role % 2 == 1)) and
            member:isAlive() and
            member:getZoneID() == bot:getZoneID() and
            dist(member:getPos(), camp) <= TANK_NEAR
        then
            return member:getPos()
        end
    end

    return camp
end

-- is somebody near so low that a cure goes first?
local function cureFirst(bot, player)
    if not CURERS[bot:getMainJob()] or bot:getMP() < CURE_MP then
        return false
    end

    for _, member in pairs(player:getPartyWithTrusts()) do
        if
            member:isAlive() and
            member:getHPP() < LOW_HPP and
            member:getZoneID() == bot:getZoneID() and
            dist(member:getPos(), bot:getPos()) <= CURE_REACH
        then
            return true
        end
    end

    return false
end

-- the monster on it to the camp. True: it walks this turn, or stays there. False: as released (with a monster on it, it stands)
local function carries(bot, st, target, camp, player)
    local id, now = bot:getID(), os.time()
    local foe     = (type(BotFoesOn) ~= 'function' or BotFoesOn(id) > 0) and foeOf(bot, target) or nil
    local walk    = st.toCamp
    if not foe then
        st.toCamp = nil
        if walk and walk.there then
            st.stayTill = now + STAY
        elseif walk and BotIsMoving(id) then
            BotStop(id)
        end

        if now >= (st.stayTill or 0) then
            return false
        end

        if not xi.bots.isCasting(bot) then
            bot:lookAt(target:getPos())
        end

        return true
    end

    if xi.bots.isCasting(bot) then
        return false
    end

    local goal = walk and walk.goal or goalOf(bot, camp, player)
    local far  = dist(bot:getPos(), goal)
    if not walk or walk.there then
        if walk and far <= START then
            return false
        elseif far <= START then
            st.toCamp = { goal = goal, there = true }
            return false
        elseif
            now < (st.toCampNext or 0) or
            foe:hasPreventActionEffect() or
            foe:hasStatusEffect(xi.effect.BIND)
        then
            return false
        end

        walk      = { goal = goalOf(bot, camp, player), since = now, next = 0 }
        st.toCamp = walk
    end

    if far <= THERE then
        walk.there = true
        return false
    elseif now - walk.since < CURE_SECS and cureFirst(bot, player) then
        return false
    elseif now - walk.since >= GIVE_UP then
        st.toCamp, st.toCampNext = nil, now + RETRY
        return false
    end

    if not BotIsMoving(id) or now >= walk.next then
        walk.goal, walk.next = goalOf(bot, camp, player), now + EVERY
        if BotMoveTo(id, walk.goal.x, walk.goal.y, walk.goal.z) == false then
            st.toCamp, st.toCampNext = nil, now + RETRY
            return false
        end
    end

    return true
end

-- the zone to ask for a line of sight, as casterTurn does. nil: an older server, or not one of the squad's characters
local function sightOf(bot)
    if type(bot.playsBySquadRules) ~= 'function' or not bot:playsBySquadRules() or type(bot.getZone) ~= 'function' then
        return nil
    end

    local zone = bot:getZone()
    return zone and type(zone.lineOfSight) == 'function' and zone or nil
end

-- the one that a White Mage has to reach with its cures: the one the monster is on, and how far off at most, as casterTurn has it
-- (server v0.5.10). nil: nobody, or a place that casterTurn does not ask it for
local function cureOf(bot, target, keep, stands)
    local on = bot:getMainJob() == 3 and not stands and (not keep or keep == 20) and target:getTarget() or nil
    if not on or not on:isAlive() or on:getID() == bot:getID() then
        return nil
    end

    local squad = keep == 20 and type(bot.playsBySquadRules) == 'function' and bot:playsBySquadRules()
    local p     = on:getPos()
    return { x = p.x, z = p.z, limit = squad and 23 or xi.bots.CASTER.cure }
end

-- the places around the monster (as casterSpot finds them), best first. sight (optional): the zone, for only those that see it.
-- cure (optional): only those that near to this one
local function places(sp, target, fp, me, camp, sight, cure)
    local C        = xi.bots.CASTER
    local furthest = rawget(_G, 'GetFurthestValidPosition')
    if type(furthest) ~= 'function' then
        return {}
    end

    local dx, dz = me.x - fp.x, me.z - fp.z
    if dx * dx + dz * dz < 0.01 then
        dx, dz = 1, 0
    end

    local own    = math.atan2(dz, dx)
    local facing = (fp.rot or 0) / 256 * 2 * math.pi
    local fight  = camp.fight or 20
    local spots, most = {}, 0

    local function add(dir, yalms)
        local ok, p = pcall(furthest, target, yalms, -dir - facing)
        if not ok or type(p) ~= 'table' or p.x == nil then
            return nil
        end

        local turn = math.atan2(p.z - fp.z, p.x - fp.x)
        local spot =
        {
            x = p.x, y = p.y or me.y, z = p.z,
            reach = math.min(yalms, dist(p, fp)),
            off   = math.abs((turn - (sp.dir or own) + math.pi) % (2 * math.pi) - math.pi),
            key   = string.format('%d', (math.floor(math.deg(turn) / 30 + 0.5) * 30) % 360),
            away  = dist(p, camp),
        }
        spot.inside = spot.away <= fight
        if
            sp.skip[spot.key] or
            sight and (spot.reach < sp.low or not sight:lineOfSight(p, fp)) or
            cure and (spot.reach < sp.low or dist(p, cure) > (cure.limit or C.cure))
        then
            return nil
        end

        spots[#spots + 1] = spot
        most              = math.max(most, spot.reach)
        return spot
    end

    -- how far out in this direction one is still within the engage distance of the camp
    local function edge(dir)
        local ox, oz = fp.x - camp.x, fp.z - camp.z
        local along  = ox * math.cos(dir) + oz * math.sin(dir)
        local rest   = along ^ 2 - (ox * ox + oz * oz) + fight ^ 2
        return rest > 0 and math.sqrt(rest) - along - 0.5 or 0
    end

    for i = 0, C.dirs - 1 do
        local dir  = own + i * 2 * math.pi / C.dirs
        local spot = add(dir, sp.want)
        if spot and not spot.inside then
            local nearer = edge(dir)
            if nearer >= sp.low and nearer < spot.reach then
                add(dir, nearer)
            end
        end
    end

    -- inside the circle first, then those that are as far from the monster as it likes to be, then the nearest to the camp spot
    for _, spot in ipairs(spots) do
        local wide = spot.reach >= most - C.tolerance
        spot.rank  = spot.inside and (wide and 1 or spot.reach >= sp.low and 2 or 4) or (wide and 3 or 5)
    end

    table.sort(spots, function(p, q)
        if p.rank ~= q.rank then
            return p.rank < q.rank
        elseif math.floor(p.away / C.tie) ~= math.floor(q.away / C.tie) then
            return p.away < q.away
        end

        return p.off < q.off
    end)

    return spots
end

local function goTo(bot, sp, fp, me, spots)
    local move = BotCombatMoveTo or BotMoveTo
    for i = 1, math.min(xi.bots.CASTER.tries, #spots) do
        local p = spots[i]
        if move(bot:getID(), p.x, p.y, p.z) ~= false then
            sp.got, sp.dir = p.reach, math.atan2(p.z - fp.z, p.x - fp.x)
            sp.order       = { x = me.x, z = me.z, key = p.key }
            return true
        end
    end

    return false
end

-- it stands at the right distance from the monster, but outside the circle: over to a place inside, when there is one
local function comeIn(bot, st, target, camp, keep, stands)
    local id, sp, now = bot:getID(), st.space, os.time()
    local me          = bot:getPos()
    if
        not sp or
        sp.walking or
        now < (st.casterMoveAt or 0) or
        dist(me, camp) <= (camp.fight or 20) or
        BotIsMoving(id) or
        xi.bots.isCasting(bot) or
        type(BotFoesOn) == 'function' and BotFoesOn(id) > 0
    then
        return
    end

    st.casterMoveAt = now + xi.bots.CASTER.every
    local fp        = target:getPos()
    local spots     = places(sp, target, fp, me, camp, sightOf(bot), cureOf(bot, target, keep, stands))
    if spots[1] and spots[1].rank <= 2 then
        goTo(bot, sp, fp, me, { spots[1] })
    end
end

-- an error in here: as released
local function try(func, ...)
    local ok, a, b = pcall(func, ...)
    if ok then
        return a, b
    end

    if os.time() >= errorAt then
        errorAt = os.time() + 60
        print(string.format('[castercamp] ERROR %s', (tostring(a):gsub('%%', ''))))
    end

    return nil
end

if
    type(xi.bots) == 'table' and
    type(xi.bots.casterTurn) == 'function' and
    type(xi.bots.casterSpot) == 'function'
then
    if xi.bots.casterTurn ~= xi.bots.casterTurnAtCamp then -- (loaded a second time: not around itself)
        xi.bots.casterTurnFirst = xi.bots.casterTurn
        xi.bots.casterSpotFirst = xi.bots.casterSpot
    end

    local firstTurn, firstSpot = xi.bots.casterTurnFirst, xi.bots.casterSpotFirst
    local current              = nil -- the camp of the caster whose turn it is

    xi.bots.casterTurnAtCamp = function(bot, st, target, keep, stands, place)
        local camp, player = nil, nil
        if place == nil and target ~= nil and target:isAlive() then
            camp, player = try(campOf, bot)
        end

        if camp and try(carries, bot, st, target, camp, player) then
            return
        elseif not camp then
            st.toCamp, st.stayTill = nil, nil
        end

        current = camp
        firstTurn(bot, st, target, keep, stands, place)
        current = nil
        if camp then
            try(comeIn, bot, st, target, camp, keep, stands)
        end
    end

    -- (with center, a place of its own rules in one boss fight: as released. blocked: the zone, when it does not see the monster
    -- from where it stands. cure: the one its cures do not reach from there, x, z and limit)
    xi.bots.casterSpotAtCamp = function(bot, sp, target, fp, me, center, blocked, cure)
        local spots = current and not center and try(places, sp, target, fp, me, current, blocked, cure) or {}
        if #spots == 0 then
            return firstSpot(bot, sp, target, fp, me, center, blocked, cure)
        end

        return goTo(bot, sp, fp, me, spots)
    end

    xi.bots.casterTurn = xi.bots.casterTurnAtCamp
    xi.bots.casterSpot = xi.bots.casterSpotAtCamp
else
    print('[castercamp] bots.lua has no casterTurn or casterSpot any more: the casters stand as released')
end
