-----------------------------------
-- XI Forever Offline: Anil's additions to the bot hunt, part "anil" of bots_hunt.lua (loaded after "parties").
-- (2026-12-20, v0.5.3 merge: upstream split bots_hunt.lua into parts and took over camps, night monsters, walks around
-- aggressive monsters and solo safety; Anil chose to keep upstream's and carry only these over.)
--   * live tuning: bots_hunt_config.lua read again every 10 s (H.applyTuning, from H.tick)
--   * diagnosis: gambit action trace, party death snapshot, solo death line (from H.think)
--   * bind and run: H.runTurn, H.bindDrag, H.strongDetour (A/B switch BIND_RUN)
--   * a party in a cave leaves for another zone instead of walking far through it (H.leaveCave, H.moveParty)
--   * A/B experiments (bots_ab.lua, H.AB) and goal-driven NM camps (bots_nm.lua, H.NM)
-- The calls into these sit in the other parts, each marked "(Anil)".
-----------------------------------
local H, P = ...
if P == nil then
    return -- run on its own (the server's FileWatcher re-runs a file that changed): bots_hunt.lua loads it
end

local HEALERS = P.HEALERS
local claimed = P.claimed
local d2 = P.d2
local foesOnParty = P.foesOnParty
local freeMob = P.freeMob
local grounded = P.grounded
local jobOf = P.jobOf
local needsRest = P.needsRest
local partyBots = P.partyBots
local prepare = P.prepare
local senses = P.senses
local sleeper = P.sleeper

local state -- the brains' state table from bots.lua (H.setup hands it to every part)
P.onSetup[#P.onSetup + 1] = function(v)
    state = v
end

-- (2026-12-12, live tuning) bots_hunt_config.lua is read again every 10 s (H.tick), so its values apply without a restart.
-- A value missing or out of range there keeps the built-in one. (2026-12-20, v0.5.3 merge: upstream's own camp and
-- party rules took over LEVEL_CAP, LEVEL_WINDOW, PARTY_SPAN, REST_*, BEAST_SPACE, NIGHT_SPACE and AGGRO_WATCH; only
-- TRACE_PARTY_ACTIONS, the A/B switches and the NM_* settings are read here now.)
function H.applyTuning(force)
    local t = os.time()
    if not force and t < (H.tuneAt or 0) then
        return
    end

    H.tuneAt = t + 10
    local path = 'modules/custom/lua/bots_hunt_config'
    package.loaded[path] = nil
    local ok, c = pcall(require, path)
    package.loaded[path] = nil
    if not ok or type(c) ~= 'table' then
        local why = tostring(ok and 'it does not return a table' or c)
        if H.tuneErr ~= why then
            print('[bots] hunt tuning: bots_hunt_config.lua not used (built-in values): ' .. why)
            H.tuneErr = why
        end

        c = {}
    else
        H.tuneErr = nil
    end

    local function num(v, lo, hi, def)
        v = tonumber(v)
        if v ~= nil and v >= lo and v <= hi then
            return math.floor(v)
        end

        return def
    end

    H.traceLevel = num(c.TRACE_PARTY_ACTIONS, 0, 2, 0)
    if H.AB then
        pcall(H.AB.configure, c) -- (2026-12-14: EXPERIMENT and the A/B switches)
    end
    if H.NM then
        pcall(H.NM.configure, c) -- (2026-12-14: NM camps, NM_* settings)
    end
    local sig = string.format('trace %d', H.traceLevel)
    if sig ~= H.tuneSig then
        print('[bots] hunt tuning: ' .. sig)
        H.tuneSig = sig
    end
end

-- (2026-12-12, diagnosis) TRACE_PARTY_ACTIONS in bots_hunt_config.lua: 1 = the gambit engine logs every action a bot of a
-- bot party starts ("[gambit] Name ma 1 -> Target ok"; ma 1 Cure, 2 Cure II), 2 = also what it turned down and why. Solo
-- bots are left out (too many lines). 0 switches it off again (also for the bots that had it).
function H.traceMark(bot, h)
    local want = 0
    if (H.traceLevel or 0) > 0 and bot:getPartySize() > 1 then
        want = H.traceLevel
    end

    if bot:getLocalVar('GAMBIT_TRACE') ~= want then
        bot:setLocalVar('GAMBIT_TRACE', want)
    end
end

-- (2026-12-12, diagnosis) when a bot of a bot party falls: where every party member was and what it was doing, one line
function H.deathSnapshot(bot)
    local parts = {}
    for _, m in ipairs(partyBots(bot)) do
        if m:getID() ~= bot:getID() then
            local ok, text = pcall(function()
                local what = m:isDead() and 'dead' or (m:hasStatusEffect(xi.effect.HEALING) and 'resting' or (m:isEngaged() and 'fighting' or 'idle'))
                local d = m:getZoneID() == bot:getZoneID() and math.floor(m:checkDistance(bot)) or -1
                return string.format('%s %s%d hp %d mp %d dist %d %s', m:getName(), jobOf(m),
                    m:getMainLvl(), m:getHPP(), m:getMPP(), d, what)
            end)
            parts[#parts + 1] = ok and text or '?'
        end
    end

    -- (2026-12-12, Anil chose "log camp spots first" after the Shakhrami wipe) where the party's camp is, how far the
    -- fallen bot was from it, and every monster on the party: how far it stands from the camp and its spawn point does
    local where = 'camp ?'
    local okW, w = pcall(function()
        local lead = bot:getPartyLeader()
        local ls = lead and state[lead:getID()]
        local camp = ls and ls.hunt and ls.hunt.camp
        if not camp then
            return 'camp ?'
        end

        local foes, seen = {}, {}
        for _, m in ipairs(partyBots(bot)) do
            local mob = m:isAlive() and m:getTarget() or nil
            if mob and not seen[mob:getID()] and mob:getZoneID() == bot:getZoneID() then
                seen[mob:getID()] = true
                local sp = mob:getSpawnPos()
                local spd = (type(sp) == 'table' and sp.x) and math.floor(math.sqrt(d2(sp, camp))) or -1
                foes[#foes + 1] = string.format('%s Lv%d at %d from camp (spawn %d) on %s', mob:getName(), mob:getMainLvl(),
                    math.floor(math.sqrt(d2(mob:getPos(), camp))), spd, m:getName())
            end
        end

        return string.format('camp %d,%d,%d (it fell %d from it) foes: %s', math.floor(camp.x), math.floor(camp.y or 0), math.floor(camp.z),
            math.floor(math.sqrt(d2(bot:getPos(), camp))), #foes > 0 and table.concat(foes, '; ') or 'none')
    end)
    if okW and w then
        where = w
    end

    local g = H.abTag(bot) -- (2026-12-14, A/B: ', group A')
    print(string.format('[bots] party at the death of %s: %s || %s%s', bot:getName(), table.concat(parts, ' | '), where,
        g ~= '' and (' || ' .. g:sub(3)) or ''))
end

-- (2026-12-12, solo diagnosis) what a bot hunting alone was doing, noted each think while it is alive: its own target
-- (when it took it: its HP/MP then, the /check, aggressive or not) and its last HP and state. H.soloDeath prints it.
function H.soloNote(bot, h, t)
    if bot:isDead() or bot:getPartySize() > 1 then
        return
    end

    local tid = h.target
    if tid and tid ~= h.snT then
        local mob = GetMobByID(tid)
        h.snT, h.snAt, h.snHp, h.snMp, h.snName, h.snCon, h.snAggro = tid, t, bot:getHPP(), bot:getMPP(), '?', -1, false
        if mob then
            h.snName = string.format('%s Lv%d', mob:getName(), mob:getMainLvl())
            local okC, c = pcall(function()
                return bot:checkDifficulty(mob)
            end)
            h.snCon = (okC and type(c) == 'number') and c or -1
            if senses then
                local okI, i = pcall(senses.info, mob)
                h.snAggro = okI and i and i.aggressive and true or false
            end
        end
    elseif not tid then
        h.snT = nil
    end

    h.snLastHp, h.snLastMp = bot:getHPP(), bot:getMPP()
    h.snState = bot:hasStatusEffect(xi.effect.HEALING) and 'resting' or (bot:isEngaged() and 'fighting' or 'idle')
    h.snPhase = tostring(h.phase)
end

function H.soloDeath(bot, h, t)
    local foes = {}
    for _, m in ipairs(foesOnParty(bot, { bot })) do
        foes[#foes + 1] = string.format('%s Lv%d hp %d', m:getName(), m:getMainLvl(), m:getHPP())
    end

    local own = 'none'
    if h.snT then
        local mob = GetMobByID(h.snT)
        own = string.format('%s (con %d%s, mob hp %d, taken %d s ago at hp %d mp %d)', h.snName or '?', h.snCon or -1,
            h.snAggro and ', aggressive' or '', mob and mob:getHPP() or -1, t - (h.snAt or t), h.snHp or -1, h.snMp or -1)
    end

    local okW, weap = pcall(function()
        return string.format('%d/%d', bot:getEquipID(xi.slot.MAIN) or 0, bot:getEquipID(xi.slot.RANGED) or 0)
    end)
    print(string.format('[bots] solo death of %s %s%d: own target %s | before: hp %d mp %d %s phase %s | on it: %s | main/ranged %s',
        bot:getName(), jobOf(bot), bot:getMainLvl(), own, h.snLastHp or -1, h.snLastMp or -1, h.snState or '?',
        h.snPhase or '?', #foes > 0 and table.concat(foes, ', ') or 'none', okW and weap or '?'))
    h.snT = nil
end


-- a party leader takes its party to a camp in another zone: it is put there (as a party leaving by Warp / Retrace /
-- a Home Point would, no walk to the zone line), its members follow it into the zone
function H.moveParty(bot, h, party, zoneId, newCamp, why)
    local okZ, zName = pcall(function()
        return GetZone(zoneId):getName()
    end)
    print(string.format('[bots] %s: it leaves for %s', why, okZ and zName or ('zone ' .. zoneId)))
    h.zone, h.camp, h.noWayMoves, h.skip, h.risky, h.riskyWhy = zoneId, newCamp, 0, {}, nil, nil
    h.target, h.phase, h.detour, h.dodgeWalk, h.safeWalk = nil, 'find', nil, nil, nil
    for _, m in ipairs(party) do
        local mst = m:getID() ~= bot:getID() and state[m:getID()]
        if mst and mst.hunt then
            mst.hunt.zone, mst.hunt.camp = zoneId, newCamp -- (the members follow their leader into the zone)
        end
    end

    BotStop(bot:getID())
    local g = grounded(GetZone(zoneId), newCamp)
    bot:setPos(g.x, g.y, g.z, 0, zoneId)
end

-- (2026-12-13, the two Maze of Shakhrami wipes: each began with "a camp elsewhere in the zone", the party walking
-- through the tunnels to it, jumped by a goblin and then a Lv24 Ghoul from its spawn beside the tunnel; Anil: "walking
-- from camp to camp is a problem in most dungeons", "even then, they would have to run to zone, that's dangerous too")
-- a cave, a dungeon (the zone's type)
H.CAVE_WALK = 60 -- yalms: a new camp further than this in a cave, the party leaves for another zone instead

function H.inCave(bot)
    local ok, cave = pcall(function()
        local dungeon = xi.zoneType and xi.zoneType.DUNGEON
        return dungeon ~= nil and bit.band(bot:getZone():getTypeMask(), dungeon) ~= 0
    end)
    return ok and cave == true
end

-- a party in a cave that would walk to a camp far off in it goes to a camp in another zone of its band instead, put
-- there at once (H.moveParty). True when it left; false (not a cave, alone, no other zone): the camp in the zone, as before.
function H.leaveCave(bot, st, h, party, why)
    if #party <= 1 or not H.inCave(bot) then
        return false
    end

    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local zoneId, newCamp = H.partyCamp(lvl, #party, senses and senses.probe(party), bot:getZoneID(), H.partyLevels(party, h))
    if not zoneId then
        return false
    end

    if h.target then
        claimed[h.target] = nil
    end

    H.moveParty(bot, h, party, zoneId, newCamp, string.format("%s's party %s, in a cave: no walk through it to a camp far off", bot:getName(), why))
    return true
end

-----------------------------------
-- (2026-12-13, Anil: "perhaps a problem is, when those parties get aggro, they don't fight back against adds?") The 122
-- party deaths of 12:55-15:26 said they do fight back: a member stood fighting beside 99 of the fallen. But 99 fell to
-- adds 3-8 levels over the party's weakest member (Valkurm and Buburimu goblins), and in 70 the nearest healer had
-- under 15 pct MP. No sleep yet at Lv13-15 (Sleep: BLM 20, RDM 25), but Bind (BLM 7, RDM 11). Anil chose "bind and run":
--  * an add STRONG_ADD levels or more over the weakest member is bound when no sleep is at hand (bots_sleep.lua) and
--    left alone while the party fights its target;
--  * bound and close to the fight: the party walks its fight away from it (H.bindDrag), out of its reach;
--  * the target down and a strong add still on the party: fought, as before, while a healer has MP and it is under
--    RUN_OVER levels over the weakest; else the party binds it and runs while it is held (H.runTurn): off to a camp in
--    another zone of its band, put there at once as on a cave leave (on foot a party never gets away: a monster on
--    someone runs at 2.5 times its speed, map.MOB_RUN_SPEED_MULTIPLIER). Not held within BIND_WAIT s: fought.
-- Pulls around an aggressive monster STRONG_ADD levels over the weakest are passed over (H.strongDetour).
-----------------------------------
H.STRONG_ADD = 3  -- levels over the weakest member
H.RUN_OVER   = 5  -- levels over the weakest: a bound add this strong is never fought, the party runs
H.DRY_MP     = 30 -- pct MP: no healer standing above this, a strong add is not fought
H.BIND_CLEAR = 12 -- yalms: a bound add this close to the party's target, the fight walks away from it
H.BIND_WAIT  = 6  -- seconds the party waits for its Bind before it runs without it

-- (2026-12-14, A/B experiments: bots_ab.lua) groups A/B by party leader; bots_hunt_config.lua BIND_RUN = 'A' turns
-- bind and run on for group A only (true/false: all).
H.AB = (function()
    local okAB, AB = pcall(require, 'modules/custom/lua/bots_ab')
    if okAB and type(AB) == 'table' then
        return AB
    end

    print('[bots] experiments off: ' .. tostring(AB))
    return nil
end)()

-- is bind and run on for this bot's party (BIND_RUN switch, by its group)
function H.bindRunOn(bot)
    return not H.AB or H.AB.on('BIND_RUN', bot)
end

-- ', group A' or '' for a log line
function H.abTag(bot)
    if not H.AB then
        return ''
    end

    local ok, tag = pcall(H.AB.tag, bot)
    return ok and tag or ''
end

-- the level of the party's weakest standing member, and the best MP (pct) among its healers standing here (nil: none)
function H.partyShape(bot, party)
    local probe = senses and senses.probe(party) or bot
    local mp
    for _, m in ipairs(party) do
        local ok, v = pcall(function()
            return m:isAlive() and m:getZoneID() == bot:getZoneID() and HEALERS[jobOf(m)] and m:getMPP() or nil
        end)
        if ok and type(v) == 'number' and (not mp or v > mp) then
            mp = v
        end
    end

    return probe:getMainLvl(), mp
end

-- the aggressive monsters STRONG_ADD levels or more over the weakest member by the straight way from `from` to the
-- target (the ones a detour went around): a pull with any of them is passed over
function H.strongDetour(target, mobs, from, probe)
    local out = {}
    local ok, _, adds = pcall(senses.pullRisk, target, mobs, from, probe, nil)
    for _, m in ipairs(ok and adds or {}) do
        if m:getMainLvl() >= probe:getMainLvl() + H.STRONG_ADD then
            out[#out + 1] = m
        end
    end

    return out
end

-- in a fight: a strong add bound close to the party's target, the camp steps away from it and the one the target is
-- on walks it there (as H.chainWatch does). Twice a fight at most.
function H.bindDrag(bot, h, party, target, t)
    if not sleeper or not senses or not h.cc or #party < 2 or not h.camp or t < (h.bindDragAt or 0) or not H.bindRunOn(bot) then
        return false
    end

    h.bindDragAt = t + 2
    local tid = target:getID()
    h.bindDrags = h.bindDrags or {}
    if (h.bindDrags[tid] or 0) >= 2 then
        return false
    end

    local probe = senses.probe(party) or bot
    local plvl = probe:getMainLvl()
    local tp = target:getPos()
    for addId, c in pairs(h.cc) do
        local add = c.kind == 'bind' and addId ~= tid and GetMobByID(addId) or nil
        if
            add and add:isAlive() and add:getMainLvl() >= plvl + H.STRONG_ADD and sleeper.held(h, add, t) and
            d2(add:getPos(), tp) <= H.BIND_CLEAR * H.BIND_CLEAR
        then
            local step = H.stepAside(bot, h, add, probe, plvl, H.STRONG_ADD)
            if not step then
                return false
            end

            h.bindDrags[tid] = (h.bindDrags[tid] or 0) + 1
            h.camp = step
            local okH, holder = pcall(function()
                return target:getTarget()
            end)
            local hs = okH and holder and state and state[holder:getID()] and state[holder:getID()].hunt
            if hs then
                hs.dragTo, hs.dragUntil = step, t + 20
            end

            print(string.format("[bots] %s's party walks its fight with %s away from %s Lv%d (bound; its weakest is Lv%d)",
                bot:getName(), target:getName(), add:getName(), add:getMainLvl(), plvl))
            return true
        end
    end

    return false
end

-- out of a fight (its target down): a strong add on the party that it cannot carry (no healer with MP, or RUN_OVER
-- over the weakest) is bound, and once it is held the party runs. True when the turn is taken (binding or gone).
function H.runTurn(bot, st, h, party, t)
    if not sleeper or t < (h.runAt or 0) then
        return false
    end

    if not H.bindRunOn(bot) then
        h.runFrom, h.runUntil = nil, nil -- (2026-12-14: switched off for its group)
        return false
    end

    -- (2026-12-14, Thorulag in Buburimu) only the party's own leader runs: a second bot holding a stale lead ran on its
    -- own to another camp and died walking back to the others
    local lead = bot:getPartyLeader()
    if not lead or lead:getID() ~= bot:getID() then
        return false
    end

    h.runAt = t + 1
    local plvl, mp = H.partyShape(bot, party)
    local strong
    for _, m in ipairs(foesOnParty(bot, party)) do
        if m:getMainLvl() >= plvl + H.STRONG_ADD and (not strong or m:getMainLvl() > strong:getMainLvl()) then
            strong = m
        end
    end

    if not strong then
        h.runFrom, h.runUntil = nil, nil
        return false
    end

    local dry = mp == nil or mp < H.DRY_MP
    if not dry and strong:getMainLvl() < plvl + H.RUN_OVER then
        return false -- (a healer with MP, and not far too strong: the party fights it, as before)
    end

    -- a new one to run from: H.BIND_WAIT s for a Bind (nobody hits it meanwhile: heldAdd). Nobody can bind it, or the
    -- Bind does not land in time: the party runs all the same (the move is instant, a Bind only buys the cast time)
    if h.runFrom ~= strong:getID() then
        h.runFrom, h.runUntil = strong:getID(), t + H.BIND_WAIT
    end

    local held = sleeper.sleepLeft(strong) > 0
    if not held and t < h.runUntil then
        local trying = sleeper.hold(h, party, strong, t, function(line)
            print('[bots] ' .. line)
        end, function()
            return true
        end)
        if trying then
            return true
        end
    end

    local lvl = math.min(bot:getMainLvl(), h.huntLvl or 99)
    local zoneId, newCamp = H.partyCamp(lvl, #party, senses and senses.probe(party), bot:getZoneID(), H.partyLevels(party, h))
    if not zoneId then
        return false
    end

    if h.target then
        claimed[h.target] = nil
    end

    for _, m in ipairs(party) do
        if m:isEngaged() then
            BotAttackOff(m:getID())
        end
    end

    local why = string.format("%s's party runs from %s Lv%d (%s; its weakest is Lv%d, healer MP %s)", bot:getName(),
        strong:getName(), strong:getMainLvl(), held and 'held' or 'not bound', plvl, mp and tostring(mp) or 'none')
    h.runFrom, h.runUntil = nil, nil
    H.moveParty(bot, h, party, zoneId, newCamp, why)
    -- the living members go with it, beside the new camp (left behind, each walked back alone)
    for i, m in ipairs(party) do
        if m:getID() ~= bot:getID() and not m:isDead() then
            BotStop(m:getID())
            local g = grounded(GetZone(zoneId), { x = newCamp.x + i, y = newCamp.y, z = newCamp.z + 1 })
            m:setPos(g.x, g.y, g.z, 0, zoneId)
        end
    end
    if needsRest(bot, party) then
        h.phase, h.restSince = 'rest', nil -- (it ran with its healer dry: a rest first at the new camp)
    end

    return true
end

-- (2026-12-14, Anil: "make bots camp nms ... there should be a purpose behind it") goal-driven NM camps, bots_nm.lua.
-- What it needs from here goes on H.
H.freeMob, H.claimed, H.grounded, H.prepare = freeMob, claimed, grounded, prepare
H.stateOf = function(id)
    return state and state[id]
end
H.NM = (function()
    local okN, N = pcall(require, 'modules/custom/lua/bots_nm')
    if okN and type(N) == 'table' and N.setup then
        N.setup(H)
        return N
    end

    print('[bots] nm camps off: ' .. tostring(N))
    return nil
end)()

pcall(H.applyTuning, true)

