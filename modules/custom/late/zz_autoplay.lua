-----------------------------------
-- Auto-play for your own character (written for Anil, 2026-12-22, coordinator issue 241). You stay logged in, and the server
-- plays your character at a camp: it runs to the monster around obstacles, turns to it, stays in reach, runs after it when it
-- goes for somebody else, and comes back to camp. What it does in the fight is up to your gambits (!gambits on).
--   !autoplay on                 the place where you stand becomes the camp
--   !autoplay off  or  !letgo    you have your keys back as soon as the character stands still
--   !autoplay toggle             on when it is off, off when it is on. For one key: /bind F10 /say !autoplay toggle
--   !autoplay                    what it does now, how many monsters are there and why it leaves them alone, and the settings
--   !autoplay range 20           how far from the camp it looks for monsters (without a squad camp), 80 at most. The server puts a
--                                monster anywhere in its region each time it comes back, often outside a small range: with every
--                                kill there are fewer, and he waits. The chat then says how far the others are
--   !autoplay levels 3 8         monsters of these levels only | levels off: up to your own level
--   !autoplay turn off           it does not turn the monster away from the party (below) | turn on: it does, as it begins
--   !autoplay minutes 120        it ends by itself after this time, from now on | minutes off: no time limit, as it begins
-- With a squad camp (!squad camp) it pulls nothing: it fights your attack order, what the puller brings and what attacks the
-- party. Without one it goes for a monster near the camp.
-- As the Tank of the squad (Gambits, Party roles) it walks a monster that is on it to the camp spot and fights it there. One that
-- does not come (it casts, shoots, sleeps) is fought where it stands.
-- There it then goes past the monster to its far side, so that it looks away from the mages (or the camp spot) and what it does in a
-- cone hits only the tank. Once for a monster, and again only when it looks at them for some seconds. Without room there: beside it.
-- What the party fights is its fight by the same rule as for your mates: within the range of the camp, and up to twice that far
-- when the monster is beside a member who is out there. As long as there is such a monster it does not go home and does not sit
-- down. When it does leave one alone, the server log has a line with the monster, the place and the reason.
-- Nobody has to be at the PC. It fights on with little health and may die. Between fights it sits down at the camp when health
-- (or MP, for a job that lives on it) is low, and stands up when it has recovered or when something attacks. With a squad camp
-- it rests as the mates do: until full, and not at all after !squad camp rest off.
-- After a death it waits. It takes no raise and does not return to the home point, that is up to you. Once raised it walks back
-- to the camp, rests, waits until it is no longer weak and goes on.
-- It never walks into the area where your game changes the zone. When a monster goes to somebody past a zone line, it does not
-- follow but goes on with what is on this side, or waits at the camp, until the monster comes back.
-- It lets go by itself when you change the area, when your game stops answering, after the time limit if you set one, and after an
-- error in this file.
--
-- How: only your game client is told "the server moves you" (lua/autoplay_packets.lua), and every 0.4 seconds where to go. The
-- client walks there and reports its place as always, so reach, facing and gambits work as when you walk. The way comes from
-- lua/autoplay_nav.lua, because the server gives Lua no way to walk along. Where the zone lines are says lua/autoplay_exits.lua.
-- Lives in modules/custom/late so server updates keep it. Delete this file (and restart) to remove it.
-----------------------------------
require('modules/module_utils')
local Nav     = require('modules/custom/lua/autoplay_nav')
local Packets = require('modules/custom/lua/autoplay_packets')

-- the areas in which the game client changes the zone. Without them it plays as if there were none
local listed, Exits = pcall(require, 'modules/custom/lua/autoplay_exits')
if not listed or type(Exits) ~= 'table' then
    print('[autoplay] no list of the zone lines (autoplay_exits.lua): it may walk over them')
    Exits = {}
end

-- what a monster notices, and whether it would attack
local sensed, Senses = pcall(require, 'modules/custom/lua/bots_senses')
if not sensed or type(Senses) ~= 'table' then
    Senses = nil
end

-----------------------------------
local m = Module:new('zz_autoplay')

-- Who may use it: character id and name. Nobody else can switch it on. (Owl: Anil's own yes, 2026-12-22)
local ALLOWED = { [1] = 'Owl', [2] = 'Xctltest' }

local RANGE          = 20      -- when nothing else is set
local MOST_RANGE     = 80      -- and the most that can be set
local IDLE_SECS      = 15      -- nothing to fight for so long: the server log says why,
local IDLE_AGAIN     = 60      -- and again after so long
local REST_HPP       = 70      -- sits down between fights below this, and goes for no new monster of its own
local REST_MPP       = 40      -- the same for MP, for the jobs in MP_JOBS
local FULL_HPP       = 95      -- recovered: stands up again
local FULL_MPP       = 90
local SIT_SECS       = 4       -- on its feet for so long before it sits down: time for a cure from its gambits
local VAIN_SECS      = 60      -- resting that brings nothing for so long (a disease, an avatar that is out) is given up
local VAIN_PAUSE     = 120     -- for so long
local LEASH          = 20      -- yalms beyond the range at which a monster is given up
local WIDER          = 2       -- a monster beside a member further out is the party's fight up to so many times the range, as the
local BESIDE         = 8       -- mates see it, when it is so many yalms from the member (CAMP_LEASH, CAMP_LEASH_SIDE in lua/bots.lua),
local OWN_LEASH      = 60      -- and what the puller brought up to here (CAMP_OWN_LEASH)
local PULL_NEAR      = 10      -- a monster that is being pulled is nobody's until it is so near to the camp (CAMP_PULL_NEAR)
local SPEED          = 0.2     -- yalms a second that the told place goes, for each point of speed: twice what the character runs
local LEAD           = 7       -- yalms that it is ahead of the client at most. The client runs at full speed only then: in each
                               -- tick it makes about a quarter of the way to the told place (measured)
local AHEAD          = 1.5     -- seconds that the client is behind: aim so far ahead of a monster that runs away
local MOST_WAY       = 150     -- yalms of the longest way it takes
local FAR_WAY        = 12      -- a way that ends so near to a monster that fights the party is taken: rather near than not at all
local POLYGONS       = 150     -- of the walking map, for each tick of a search
local STALL_SECS     = 4       -- told to walk and standing for so long: plan again
local STALLS         = 4       -- and after so many: something is wrong, let go
local SKIP_SECS      = 60      -- a monster without a way to it is left alone for so long
local AGAIN_SECS     = 5       -- but one that fights the party only so long
local PLAIN_SECS     = 1.5     -- no way to where a monster runs: straight to where it is, for so long
local NOTE_SECS      = 300     -- the same line about a monster in the server log not again for so long
local PAST_SECS      = 60      -- a monster past a zone line is looked at again after so long,
local PAST_MOVE      = 3       -- or when it has gone so many yalms and may have come back, but not at once:
local PAST_WAIT      = 2       -- seconds
local TOO_CLOSE      = 0.6     -- yalms
local TIGHT          = 0.2     -- yalms beside a straight line that must be free in a tight place
local NEAR_LINE      = 4       -- yalms that the camp moves without a word when it was too near to a zone line
local LOOK_SECS      = 1.5     -- after a fight it looks around for so long before it walks back
local KEY_SECS       = 1.5     -- a key pressed again within so long counts once

local NO_WAY = 'no way to it'

-- the walk of the tank to the camp spot, when lua/bots.lua has no numbers for it (xi.bots.CAMP_TANK, explained there)
local TANK = { DEAD_ZONE = 4.5, IN = 2.5, THERE = 1.5, WAIT = 4, GIVE_UP = 15, RETRY = 10 }
local STAYS = 3                -- yalms. A monster that did not come is not walked home again before it has moved so far

-- the monster looks away from the party (turnAway)
local TURN =
{
    CONE   = 45,    -- degrees to each side of where it looks. A cone move of the server hits 22.5 (findWithinCone)
    GAIN   = 0.3,   -- it must be worth it: so much less in the cosine of the angle, for each mate
    BACK   = 6,     -- yalms from the monster: who is nearer fights beside it or stands behind the tank, and moves with it
    FAR    = 22,    -- yalms from the monster: who is further away does not count
    AROUND = 8,     -- yalms: other monsters on the tank that count
    FIRST  = 1,     -- seconds that it must look at the party, the first time
    AGAIN  = 4,     -- and after that
    PAUSE  = 8,     -- seconds between two walks, and after a look for a place that found none
    MOST   = 3,     -- walks for one monster
    WAY    = 8,     -- seconds that a walk may take
    LEFT   = 20,    -- percent of the monster's health: below that it is over soon
    STEPS  = 16,    -- places around the monster to choose from
    CLOSE  = 1.2,   -- yalms from the monster at least
    STEP_Y = 1.5,   -- yalms higher or lower: that is other ground
    ALERT  = 3,     -- yalms added to the distance at which a monster notices somebody
}

local WORDS = { on = 'on', start = 'on', off = 'off', stop = 'off', toggle = 'toggle' }

-- weapon skills, abilities and items: no walk around the monster now
local ACTS = { [xi.action.category.WEAPONSKILL_FINISH] = true, [xi.action.category.JOBABILITY_FINISH] = true }

-- main jobs that rest for MP too
local MP_JOBS = {}
for _, job in ipairs({ 'WHM', 'BLM', 'RDM', 'PLD', 'DRK', 'SMN', 'BLU', 'SCH', 'GEO', 'RUN' }) do
    MP_JOBS[xi.job[job]] = true
end

local BUSY  = { [xi.action.category.MAGIC_CASTING] = true, [xi.action.category.RANGED_START] = true, [xi.action.category.ITEM_USING] = true }

-- abilities on a monster in front of you: the gambits would try them from too far away, again and again
local NEAR_ABILITIES =
{
    [''] = { 'provoke', 'shield_bash', 'weapon_bash', 'steal', 'mug', 'jump', 'high_jump', 'super_jump' },
    -- the server loads these only when their expansion is on (data/abilities.yaml and settings/main.lua)
    ROTZ    = { 'chi_blast' },
    TOAU    = { 'angon' },
    WOTG    = { 'animated_flourish', 'desperate_flourish', 'violent_flourish', 'box_step', 'quickstep', 'stutter_step' },
    ABYSSEA = { 'feather_step', 'despoil', 'spirit_jump', 'soul_jump' },
}

local drives  = {} -- [char id] = what the server does with this character now
local pressed = {} -- [char id] = when !autoplay toggle came last
local ended   = {} -- [char id] = when it let go last

xi.autoplay = { drives = drives }

local function say(player, ...)
    player:printToPlayer(string.format('[Auto-play] %s', string.format(...)), xi.msg.channel.SYSTEM_3)
end

local function dist(a, b)
    return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
end

-- the rotation (0 to 255) that looks from a to b, as common/utils.cpp worldAngle
local function bearing(a, b)
    return math.floor(-math.atan2(b.z - a.z, b.x - a.x) * 128 / math.pi + 0.5) % 256
end

local function setting(player, name, default)
    local value = player:getCharVar(name)
    return value > 0 and value or default
end

-- when it ends by itself: so many minutes from now, or never
local function limit(player)
    local minutes = player:getCharVar('AUTOPLAY_MINUTES')
    return minutes > 0 and GetSystemTime() + minutes * 60 or math.huge
end

-----------------------------------
-- letting go
-----------------------------------
-- at once
local function finish(player, d, why)
    drives[d.id] = nil
    ended[d.id]  = os.clock()
    d.map:close()
    player:removeListener('AUTOPLAY')
    if d.told then
        player:sendDebugPacket(Packets.status(player, false))
    end

    print(string.format('[autoplay] %s let go: %s', player:getName(), why))
    say(player, 'Off: %s. You have your keys back.', why)
end

-- as soon as the character stands: let go while it runs, it would jump back a few yalms
local function letGo(d, why)
    if not d.leaving then
        d.leaving  = why
        d.leaveBy  = d.now + 5
        d.target   = nil
    end
end

-----------------------------------
-- whom to fight
-----------------------------------
local function fightable(mob)
    return mob ~= nil and mob:getObjType() == xi.objType.MOB and mob:isSpawned() and mob:isAlive() and not mob:getUntargetable()
end

-- is it so near to the middle of the camp?
local function near(d, who, range)
    local p = who:getPos()
    return dist(p, d.spot) <= range and math.abs(p.y - d.spot.y) < 14
end

-- whom of the party, or whose pet, does it fight? nil: nobody of them
local function victim(player, mob)
    local foe = mob:isEngaged() and mob:getTarget() or nil
    if not foe then
        return nil
    end

    for _, member in pairs(player:getPartyWithTrusts()) do
        local pet = member:getPet()
        if member:getID() == foe:getID() or pet and pet:getID() == foe:getID() then
            return foe
        end
    end

    return nil
end

-- somebody outside the party fights it
local function taken(player, mob)
    return mob:isEngaged() and
        not player:hasClaim(mob) and
        mob:getTarget() ~= nil and
        not victim(player, mob)
end

-- is it past a zone line, as far as we know?
local function past(player, d, mob)
    local known = d.past[mob:getID()]
    if not known then
        return false
    end

    local p = mob:getPos()
    if
        dist(p, known.at) >= PAST_MOVE and
        not d.map:atArea(known.at) and
        not d.map:atArea(p) and
        not d.map:barred(known.at, p)
    then
        known.at = p -- (it only walks around on the other side)
    end

    if
        d.now < known.till and
        (d.now < known.from or dist(p, known.at) < PAST_MOVE) and
        dist(d.client, p) > player:getMeleeRange(mob) - 0.4 and
        not d.map:clear(d.client, p)
    then
        return true
    end

    d.past[mob:getID()] = nil
    return false
end

-- the puller is still on its way with it, and it has not turned to somebody else
local function pulled(d, info, mob)
    if
        not info or
        info.state ~= 'pulling' or
        not info.targetEnt or
        info.targetEnt:getID() ~= mob:getID() or
        near(d, mob, PULL_NEAR)
    then
        return false
    end

    local foe = info.pullerBot and mob:isEngaged() and mob:getTarget() or nil
    return not foe or foe:getID() == info.pullerBot
end

-- is it the camp's fight? The mates' rule (campTarget in lua/bots.lua)
local function ours(player, d, info, mob)
    if pulled(d, info, mob) then
        return false
    elseif near(d, mob, d.range) then
        return true
    end

    local foe = victim(player, mob)
    if not foe then
        return false
    elseif info and mob:getTargID() == player:getLocalVar('SQUAD_CAMP_FOCUS') then
        return near(d, mob, OWN_LEASH)
    end

    return near(d, mob, math.min(d.range * WIDER, d.range + LEASH)) and
        (not near(d, foe, d.range) or dist(mob:getPos(), foe:getPos()) <= BESIDE)
end

-- why he leaves this one alone, nil when he does not
local function against(player, d, info, mob)
    local id = mob:getID()
    if (d.skip[id] or 0) >= d.now then
        return d.why[id]
    elseif past(player, d, mob) then
        return 'past a zone line'
    elseif pulled(d, info, mob) then
        return 'still being pulled'
    elseif not ours(player, d, info, mob) then
        return 'too far out'
    end

    return nil
end

-- is it the Tank of Gambits' Party roles? (1, or 16 and the roles as bits. The job alone does not count, as xi.bots.campTank)
local function isTank(player)
    local role = player:getCharVar('SQUAD_PROLE_ME')
    return role == 1 or (role > 16 and role <= 47 and role % 2 == 1)
end

-- a link of the monster that is being pulled, still after the puller: that one goes first, for a few seconds (the mates' rule and
-- their clock, xi.bots.linkWaits in lua/bots.lua. An older one has none)
local function waits(info, mob)
    local ask = info and xi.bots and xi.bots.linkWaits
    if type(ask) ~= 'function' then
        return false
    end

    local ok, wait = pcall(ask, info, mob)
    return ok and wait == true
end

-- the monsters that the party fights, or that fight the party: func(monster) for each until it returns true
local function eachFoe(player, d, func)
    local party = player:getPartyWithTrusts()
    for _, member in pairs(party) do
        local mob = member:getZoneID() == d.zone and member:isEngaged() and member:getTarget() or nil
        if fightable(mob) and func(mob) then
            return
        end
    end

    for _, member in pairs(party) do
        if member:getZoneID() == d.zone then
            for _, mob in ipairs(member:getNotorietyList()) do
                if fightable(mob) and mob:isEngaged() and func(mob) then
                    return
                end
            end
        end
    end
end

-- what the mates would fight: the monster the puller brought, or brings and is at the camp already, then what a member fights (for
-- the tank one that the party has claimed first), then what fights the party, the nearest to the camp first and after that further out.
-- A link that waits is nobody's, also when a member hits it already (since server v0.5.10)
local function partyFoe(player, d, info)
    local focus = info and player:getLocalVar('SQUAD_CAMP_FOCUS') or 0
    local mob   = focus ~= 0 and player:getEntity(focus) or nil
    if fightable(mob) and not against(player, d, info, mob) then
        return mob
    end

    mob = info and info.state == 'pulling' and info.targetEnt or nil
    if fightable(mob) and victim(player, mob) and not against(player, d, info, mob) then
        return mob
    end

    local tank, unclaimed = info and isTank(player), nil
    for _, member in pairs(player:getPartyWithTrusts()) do
        mob = member:getZoneID() == d.zone and member:isEngaged() and member:getTarget() or nil
        if fightable(mob) and not against(player, d, info, mob) and not waits(info, mob) then
            if not tank or player:hasClaim(mob) then
                return mob
            end

            unclaimed = unclaimed or mob
        end
    end

    if unclaimed then
        return unclaimed
    end

    -- (the map server's own answer, squad.cpp. An older one has none)
    local ask = rawget(_G, 'SquadPartyFoes')
    if type(ask) == 'function' then
        for _, range in ipairs({ d.range, math.min(d.range * WIDER, d.range + LEASH) }) do
            local ok, count, _, targid = pcall(ask, player, d.spot.x, d.spot.y, d.spot.z, range)
            mob = ok and count > 0 and player:getEntity(targid) or nil
            if fightable(mob) and not against(player, d, info, mob) and not waits(info, mob) then
                return mob
            end
        end
    end

    -- (it names only the nearest, and that may be one that he cannot reach, or a link that waits)
    local best, bestAt = nil, math.huge
    eachFoe(player, d, function(foe)
        local far = dist(d.client, foe:getPos())
        if far < bestAt and not against(player, d, info, foe) and not waits(info, foe) then
            best, bestAt = foe, far
        end
    end)

    return best
end

-- one line in the server log for a monster of the party that he leaves alone, for each reason one
local function note(player, d, mob, does, why)
    local id  = mob:getID()
    local key = string.format('%d %s', id, why)
    if (d.noted[key] or 0) > d.now then
        return
    end

    d.noted[key] = d.now + NOTE_SECS
    local foe    = mob:getTarget()
    print(string.format('[autoplay] %s %s: %s %d is %.0f yalms from the camp, on %s: %s', player:getName(), does, mob:getName(), id,
        dist(mob:getPos(), d.spot), foe and foe:getName() or 'nobody', why))
end

-- why he does not begin a fight with this living monster near the camp, nil when he would
local function unfit(player, d, mob, low, high)
    local id, level = mob:getID(), mob:getMainLvl()
    if mob:getUntargetable() then
        return 'under the ground or hidden'
    elseif mob:isEngaged() then
        return 'in a fight with somebody else'
    elseif mob:isNM() then
        return 'notorious'
    elseif level < low or level > high then
        return 'not of your levels'
    elseif math.abs(mob:getPos().y - d.spot.y) >= 14 then
        return 'too far up or down'
    elseif (d.skip[id] or 0) >= d.now then
        return d.why[id] or NO_WAY
    elseif past(player, d, mob) then
        return 'past a zone line'
    end

    return nil
end

-- the nearest free monster in the range, and what else there is: how many in the range and why he leaves them alone, and how many
-- he would fight if the range were wider
local function prey(player, d)
    local low  = setting(player, 'AUTOPLAY_LOW', 1)
    local high = setting(player, 'AUTOPLAY_HIGH', player:getMainLvl())
    local seen = { inside = 0, free = 0, why = {}, outside = 0, nearest = math.huge }
    local best, bestAt = nil, math.huge
    for _, mob in pairs(player:getZone():getMobs()) do
        if
            mob:getObjType() == xi.objType.MOB and
            mob:isSpawned() and
            mob:isAlive() and
            mob:getAllegiance() == xi.allegiance.MOB
        then
            local p    = mob:getPos()
            local away = dist(p, d.spot)
            if away <= d.range then
                local why   = unfit(player, d, mob, low, high)
                seen.inside = seen.inside + 1
                if why then
                    seen.why[why] = (seen.why[why] or 0) + 1
                else
                    seen.free = seen.free + 1
                    local far = dist(d.client, p)
                    if far < bestAt then
                        best, bestAt = mob, far
                    end
                end
            elseif away <= MOST_RANGE and not unfit(player, d, mob, low, high) then
                seen.outside = seen.outside + 1
                seen.nearest = math.min(seen.nearest, away)
            end
        end
    end

    return best, seen
end

-- the same in words
local function inWords(d, seen)
    local parts = {}
    for why, count in pairs(seen.why) do
        parts[#parts + 1] = string.format('%d %s', count, why)
    end

    table.sort(parts)
    if seen.free > 0 then
        table.insert(parts, 1, string.format('%d free to fight', seen.free))
    end

    local inside = seen.inside == 0 and 'no monster' or
        string.format('%d %s, %s', seen.inside, seen.inside == 1 and 'monster' or 'monsters', table.concat(parts, ', '))
    local outside = seen.outside > 0 and
        string.format(' %d more up to %d yalms, the nearest at %.0f.', seen.outside, MOST_RANGE, math.ceil(seen.nearest)) or ''
    return string.format('within %d yalms of the camp %s.%s', d.range, inside, outside)
end

-- why he looks for no monster at all now, nil when he does
local function holds(player, d, info)
    if info then
        return 'With a squad camp it pulls nothing: it fights what the puller brings and what you order.'
    elseif player:hasStatusEffect(xi.effect.WEAKNESS) then
        return 'It waits until you are no longer weak.'
    elseif d.tired or player:hasStatusEffect(xi.effect.HEALING) then
        return 'It waits until you have rested.'
    end

    return nil
end

-- nothing to fight for a while: why, in the server log, and once in the chat when a wider range would help
local function tellIdle(player, d, info)
    if info then
        d.emptyAt = nil
        return
    end

    d.emptyAt = d.emptyAt or d.now
    if d.now - d.emptyAt < IDLE_SECS or d.now < d.tellAt then
        return
    end

    d.tellAt      = d.now + IDLE_AGAIN
    local _, seen = prey(player, d)
    local why     = holds(player, d, info)
    print(string.format('[autoplay] %s had nothing to fight for %.0f s: %s%s', player:getName(), d.now - d.emptyAt, inWords(d, seen),
        why and string.format(' %s', why) or ''))
    if not why and seen.outside > 0 and d.hinted ~= d.range then
        d.hinted = d.range
        say(player, 'Nothing to fight: %s With !autoplay range %d it goes there too.', inWords(d, seen), MOST_RANGE)
    end
end

local function choose(player, d, info)
    -- your attack order goes before everything
    local ordered = player:getLocalVar('SQUAD_ATTACK_TARGET')
    local mob     = ordered ~= 0 and player:getLocalVar('SQUAD_ATTACK_ZONE') == d.zone and player:getEntity(ordered) or nil
    if
        fightable(mob) and
        near(d, mob, d.range + LEASH) and
        not past(player, d, mob)
    then
        return mob
    end

    -- then the monster it has: until that is dead, whomever it goes for
    mob = d.target and player:getEntity(d.target.targid) or nil
    if
        fightable(mob) and
        mob:getID() == d.target.id
    then
        local why = nil
        if past(player, d, mob) then
            why = 'past a zone line'
        elseif not near(d, mob, d.range + LEASH) and not ours(player, d, info, mob) then
            why = 'too far out'
        elseif taken(player, mob) then -- (somebody else was faster)
            why = 'somebody outside the party fights it'
            d.skip[d.target.id], d.why[d.target.id] = d.now + SKIP_SECS, why
        else
            return mob
        end

        if mob:isEngaged() then
            note(player, d, mob, 'leaves it', why)
        end
    end

    mob = partyFoe(player, d, info)
    if mob then
        return mob
    end

    -- something else (auto-assist, the game's own auto-target) engaged it
    mob = player:isEngaged() and player:getTarget() or nil
    if
        fightable(mob) and
        near(d, mob, d.range + LEASH) and
        (d.skip[mob:getID()] or 0) < d.now and
        not pulled(d, info, mob) and
        not past(player, d, mob)
    then
        return mob
    end

    if d.now < d.preyAt or holds(player, d, info) then
        return nil
    end

    d.preyAt = d.now + 2
    return (prey(player, d))
end

-----------------------------------
-- resting
-----------------------------------
-- does it need a rest? From low until recovered
local function tired(player, d, info)
    if
        d.now < d.vainTill or
        info and xi.squad.campRestOn and not xi.squad.campRestOn(player)
    then
        return false
    end

    local magic = player:getMaxMP() > 0 and (info or MP_JOBS[player:getMainJob()])
    local hpp   = player:getHPP()
    local mpp   = magic and player:getMPP() or 100
    if info then -- (as the mates at a squad camp)
        return hpp < 100 or mpp < 100
    elseif hpp < REST_HPP or mpp < REST_MPP then
        return true
    end

    return d.tired and (hpp < FULL_HPP or mpp < FULL_MPP)
end

-- at the camp and nothing to fight: sit down as /heal does (packets/c2s/0x0e8_camp.cpp)
local function rest(player, d)
    local points = player:getHP() + player:getMP()
    if points > d.points then
        d.points, d.gainAt = points, d.now
    elseif d.now - d.gainAt > VAIN_SECS then
        d.vainTill, d.tired = d.now + VAIN_PAUSE, false
        return
    end

    if
        d.now >= d.sitAt and
        d.moved < 0.1 and
        dist(d.client, d.at) < 0.5 and
        not player:isEngaged()
    then
        d.sitAt = d.now + SIT_SECS -- (something may end it at once)
        player:addStatusEffect(xi.effect.HEALING, { power = 0, duration = 0, tick = xi.settings.map.HEALING_TICK_DELAY, origin = player })
    end
end

-----------------------------------
-- walking
-----------------------------------
-- may the told place be there? The client runs straight to it from behind, so around a corner it has to catch up first
local function mayLead(d, to)
    if dist(d.client, d.at) <= 1 then
        return true
    elseif dist(d.client, to) > LEAD then
        return false
    end

    -- where the way itself has no room beside it, a narrow line must do, or the client would creep
    return d.map:clear(d.client, to) or
        not d.map:clear(d.at, to) and d.map:clear(d.client, to, TIGHT)
end

-- how the monster moves, in yalms a second (smoothed over a few ticks)
local function drift(d, p)
    local last, secs = d.target.at, math.max(d.secs, 0.1)
    local vx, vz     = 0, 0
    if last and dist(last, p) / secs < 15 then -- (faster: it was put somewhere else)
        vx, vz = (p.x - last.x) / secs, (p.z - last.z) / secs
    end

    d.target.at = p
    d.target.vx = ((d.target.vx or 0) + vx) / 2
    d.target.vz = ((d.target.vz or 0) + vz) / 2
end

-- where to run: a monster that runs away is somewhere else when the client gets there. Not ahead of one that comes
local function aim(d, p)
    local vx, vz = d.target.vx, d.target.vz
    local speed  = math.sqrt(vx ^ 2 + vz ^ 2)
    local away   = vx * (p.x - d.client.x) + vz * (p.z - d.client.z)
    if
        speed < 1 or
        away < 0.3 * speed * dist(p, d.client) or
        d.now < (d.target.plain or 0)
    then
        return p, false
    end

    local ahead = { x = p.x + vx * AHEAD, y = p.y, z = p.z + vz * AHEAD }
    return d.map:along(p, ahead, speed * AHEAD), true
end

-- one tick toward goal, up to this distance from it. False when there is no way, and true with it when that is because of a zone
-- line. A way that ends short of the goal is taken when it comes so near: reach at a zone line, else close. true, true: it is at
-- that end
local function walk(player, d, goal, stop, reach, close)
    if not d.search and (not d.way or dist(d.goal, goal) > 1.5) then
        d.goal  = { x = goal.x, y = goal.y, z = goal.z }
        d.short = false
        if d.map:clear(d.at, d.goal) then
            d.way = { d.goal }
        else
            d.way, d.search = nil, d.map:search(d.at, d.goal, MOST_WAY)
        end
    end

    if d.search then
        if not d.search:step(POLYGONS) then
            return true -- (it stands while it thinks)
        end

        local search = d.search
        d.search, d.way = nil, search.path
        d.short         = false
        if search.partial and not search.barred then -- (it ends where the last piece of ground begins: on, up to its border)
            local way  = d.way or {}
            local last = way[#way] or d.at
            local on   = d.map:along(last, d.goal, MOST_WAY)
            if dist(on, last) > 0.1 then
                way[#way + 1] = on
            end

            d.way = way[1] and way or { last }
        end

        if not d.way then
            return false, false
        elseif search.partial then
            local left = dist(d.way[#d.way], d.goal)
            d.short    = search.barred or left > stop + 0.5
            if left > (search.barred and reach or close) then
                d.way = nil
                return false, search.barred or false
            end
        end
    end

    local left = player:getSpeed() * SPEED * d.secs
    while left > 0.01 and d.way[1] do
        local last = #d.way == 1
        local far  = dist(d.at, d.way[1]) - (last and not d.short and stop or 0)
        if far <= 0.05 then
            table.remove(d.way, 1)
        else
            local size   = math.min(left, far, 1) -- (small, or it would wait until the client is near and not go up to LEAD)
            local to, on = d.map:step(d.at, d.way[1], size)
            if not on then
                d.way = nil -- (a hole in the walking map: another way from here)
                return true
            end

            if not mayLead(d, to) then
                return true
            end

            left   = left - size
            to.rot = bearing(d.at, to)
            d.at   = to
        end
    end

    if not d.way[1] then
        d.way = nil
        return true, d.short
    end

    return true
end

-- told to walk, and it does not: true when that went on for too long
local function stalled(d)
    if d.moved > 0.3 or dist(d.client, d.at) < 2 then
        d.stallAt = d.now
        d.strode  = d.strode + d.moved
        if d.strode > 5 then
            d.stalls = 0
        end
    elseif d.now - d.stallAt > STALL_SECS then
        d.stalls, d.strode, d.stallAt = d.stalls + 1, 0, d.now
        d.at, d.way, d.search         = d.client, nil, nil
    end

    return d.stalls >= STALLS
end

-----------------------------------
-- every 0.4 seconds
-----------------------------------
-- must it stand now? Casting, shooting and using something break off when it moves
local function standing(player, d)
    if BUSY[player:getCurrentAction()] then
        if not d.busy then
            d.busy = d.moved > 0.3 and 'broken' or 'still'
        end

        -- begun on the run, the server breaks it off in any case: then rather after the monster, or stand for the next try
        return d.busy == 'still' or not d.fighting
    elseif d.busy then
        d.waitTill = d.busy == 'broken' and not d.fighting and d.now + 2.5 or 0
        d.busy     = nil
    end

    return d.now < d.waitTill or
        player:hasPreventActionEffect() or
        player:hasStatusEffect(xi.effect.BIND) or
        player:getSpeed() == 0 or
        player:isInEvent()
end

-- no way to a monster
local function noWay(player, d, mob, helps)
    local id, name = mob:getID(), mob:getName():gsub('_', ' ')
    d.why[id]      = NO_WAY
    d.target       = nil
    if not helps then
        d.skip[id] = d.now + SKIP_SECS
        note(player, d, mob, 'leaves it', NO_WAY)
        if not d.left[id] then
            d.left[id] = true
            say(player, 'No way to %s, left alone for a minute.', name)
        end

        return
    end

    d.skip[id] = d.now + AGAIN_SECS
    if not d.blocked[id] then
        d.blocked[id] = true
        note(player, d, mob, 'stands by', NO_WAY)
        say(player, 'No way to %s, it waits as near as it gets.', name)
    end
end

local function bound(mob)
    return mob:hasPreventActionEffect() or mob:hasStatusEffect(xi.effect.BIND)
end

local function tankNumbers()
    local bots, numbers = xi.bots and xi.bots.CAMP_TANK or {}, {}
    for key, own in pairs(TANK) do
        numbers[key] = bots[key] or own
    end

    return numbers
end

-- The tank keeps its monster in the middle of the squad camp: with the monster on it and further out, it walks to the camp spot
-- and the monster comes along. The rules and numbers of the bots (xi.bots.campTankTurn). True: this tick it does that
local function walkHome(player, d, info, mob, still)
    local on = info and info.x and isTank(player) and mob:isEngaged() and mob:getTarget() or nil
    if not on or on:getID() ~= player:getID() then
        d.home = nil
        return false
    end

    local T    = tankNumbers()
    local p    = mob:getPos()
    local home = d.home
    local away = dist(p, d.spot)
    if not home or home.id ~= mob:getID() then
        local stays = d.stays and d.stays.id == mob:getID() and dist(d.stays.at, p) < STAYS
        if
            away <= T.DEAD_ZONE or
            d.now < d.homeAt or
            stays or
            still or
            bound(mob) or
            BUSY[mob:getCurrentAction()]
        then
            d.home = nil
            return false
        end

        home   = { id = mob:getID(), since = d.now }
        d.home = home
    end

    -- it is in, it does not come, or the walk takes too long: it is fought where it is
    local over = away <= T.IN or
        d.now - home.since >= T.GIVE_UP or
        home.there and d.now - home.there >= T.WAIT or
        bound(mob)
    if not over and not still then
        if dist(d.client, d.spot) <= T.THERE then
            home.there = home.there or d.now
            d.way      = nil
            d.at.rot   = bearing(d.client, p)
        else
            local go, short = walk(player, d, d.spot, T.THERE - 0.5, 0, 0)
            over            = not go or short
        end
    end

    if over then
        d.home, d.way, d.search = nil, nil, nil
        if away > T.DEAD_ZONE then
            d.homeAt = d.now + T.RETRY
            d.stays  = not bound(mob) and { id = home.id, at = p } or nil
        end
    end

    return not over
end

-----------------------------------
-- the monster looks away from the party
-----------------------------------
-- the angle between two places as seen from a third, in degrees
local function apart(from, a, b)
    local turn = math.deg(math.atan2(a.z - from.z, a.x - from.x) - math.atan2(b.z - from.z, b.x - from.x))
    return math.abs((turn + 180) % 360 - 180)
end

-- a place in front of a monster
local function ahead(p)
    local dir = -p.rot * math.pi / 128
    return { x = p.x + math.cos(dir), z = p.z + math.sin(dir) }
end

-- who must not be in front of the monster: the mates that stand back, else the camp spot. Not the puller on its way, and nobody
-- whose position is with him or behind him (squad_position.h: 3, 4): they would come along
local function toSpare(player, d, info, p, reach)
    local list, back = {}, math.max(TURN.BACK, reach + 2)
    for _, member in pairs(player:getPartyWithTrusts()) do
        local position = member:getLocalVar('SQUAD_POSITION')
        if
            member:getID() ~= player:getID() and
            member:getZoneID() == d.zone and
            member:isAlive() and
            position ~= 3 and
            position ~= 4 and
            not (info.state == 'pulling' and info.pullerBot == member:getID())
        then
            local at  = member:getPos()
            local far = dist(at, p)
            if far > back and far <= TURN.FAR then
                list[#list + 1] = at
            end
        end
    end

    if not list[1] and dist(d.spot, p) > 3 then
        list[1] = d.spot
    end

    return list
end

-- how many of them do the monsters look at, and how much: with him at this place, or as it is now
local function exposed(foes, mates, place)
    local count, sum = 0, 0
    for _, p in ipairs(foes) do
        for _, mate in ipairs(mates) do
            local off = apart(p, place or ahead(p), mate)
            count     = count + (off < TURN.CONE and 1 or 0)
            sum       = sum + math.cos(math.rad(off))
        end
    end

    return count, sum
end

-- the free monsters around that would attack him: { where, how far they notice him }, ...
local function watchers(player, d)
    local list = {}
    for _, mob in pairs(player:getZone():getMobs()) do
        if fightable(mob) and not mob:isEngaged() and mob:getAllegiance() == xi.allegiance.MOB then
            local p = mob:getPos()
            if dist(p, d.client) < 40 and math.abs(p.y - d.client.y) < 14 and (not Senses or Senses.aggroesOn(mob, player)) then
                list[#list + 1] = { at = p, range = (Senses and Senses.noticeRange(Senses.info(mob)) or 15) + TURN.ALERT }
            end
        end
    end

    return list
end

-- can he stand there and get there? The monster's ground, no wall in between, no zone line, and not nearer to a watcher
local function isRoom(d, p, place, watch)
    local ground = d.map:ground(place, 0.5)
    if not ground or math.abs(ground.y - p.y) > TURN.STEP_Y or d.map:atArea(place) then
        return false
    end

    place.y = ground.y
    for _, other in ipairs(watch) do
        local far = dist(other.at, place)
        if far < other.range and far < dist(other.at, d.client) - 0.3 then
            return false
        end
    end

    return d.map:clear(p, place) and (d.map:clear(d.client, place) or d.map:clear(d.client, p))
end

-- the best place around the monster at p, in its reach, and close to it where a wall leaves no more room. nil: none that is worth
-- the walk
local function farSide(player, d, foes, mates, p, reach)
    local radius     = math.max(TURN.CLOSE, math.min(dist(d.client, p), reach - 1))
    local count, sum = exposed(foes, mates)
    local places     = {}
    for ring, out in ipairs(radius > TURN.CLOSE and { radius, TURN.CLOSE } or { radius }) do
        for i = 0, TURN.STEPS - 1 do
            local dir   = 2 * math.pi * i / TURN.STEPS
            local place = { x = p.x + math.cos(dir) * out, y = p.y, z = p.z + math.sin(dir) * out, ring = ring }
            place.count, place.sum = exposed(foes, mates, place)
            if place.count < count and sum - place.sum >= TURN.GAIN * #foes * #mates then
                places[#places + 1] = place
            end
        end
    end

    table.sort(places, function(a, b)
        if a.count ~= b.count then
            return a.count < b.count
        elseif a.ring ~= b.ring then
            return a.ring < b.ring
        end

        return a.sum < b.sum
    end)

    local watch = places[1] and watchers(player, d) or nil
    for _, place in ipairs(places) do
        if isRoom(d, p, place, watch) then
            return place
        end
    end

    return nil
end

local function endTrip(d)
    if d.trip then
        d.trip, d.way, d.search = nil, nil, nil
        d.turnAt                = d.now + TURN.PAUSE
    end
end

-- on his way to the far side. False: that is over
local function goRound(player, d, mob, p, still)
    local trip = d.trip
    if
        d.now - trip.since > TURN.WAY or
        dist(p, trip.from) > 2 or
        bound(mob)
    then
        endTrip(d)
        return false
    end

    if still or ACTS[player:getCurrentAction()] then -- (he stands for it, and goes on after that)
        trip.since, d.way, d.search = trip.since + d.secs, nil, nil
        d.at                        = { x = d.client.x, y = d.client.y, z = d.client.z }
    elseif dist(d.at, trip.place) > 0.3 then
        local on, short = walk(player, d, trip.place, 0, 0, 0)
        if not on or short then
            endTrip(d)
            return false
        end
    elseif dist(d.client, trip.place) < 0.7 then
        endTrip(d)
        return false
    end

    -- (he looks at the monster all the way: from where he is when the client hears of it, a tick later)
    local soon = { x = d.client.x + (d.at.x - d.client.x) * 0.3, z = d.client.z + (d.at.z - d.client.z) * 0.3 }
    d.at.rot   = bearing(dist(soon, p) > 0.1 and soon or d.at, p)
    return true
end

-- The tank at a squad camp, with the monster on him, goes to the side of it that is away from the party, and it turns with him.
-- True: this tick he does that
local function turnAway(player, d, info, mob, still)
    local id = mob:getID()
    local on = info and info.x and not d.noTurn and player:getCharVar('AUTOPLAY_TURN') == 0 and isTank(player) and mob:isEngaged() and mob:getTarget() or nil
    if
        not on or
        on:getID() ~= player:getID() or
        d.trip and d.trip.id ~= id
    then
        endTrip(d)
        d.looksAt = nil
        return false
    end

    local p = mob:getPos()
    if d.trip then
        return goRound(player, d, mob, p, still)
    end

    -- not yet, or not any more
    local walks, reach = d.walks[id] or 0, player:getMeleeRange(mob)
    local engaged      = player:isEngaged() and player:getTarget() or nil
    if
        d.now < d.turnAt or
        walks >= TURN.MOST or
        mob:getHPP() < TURN.LEFT or
        not engaged or
        engaged:getID() ~= id or
        dist(d.client, p) > reach or
        dist(d.client, p) < 0.3 or
        d.target.vx ^ 2 + d.target.vz ^ 2 > 0.5 or
        apart(p, ahead(p), d.client) > 30 -- (it does not turn to him)
    then
        d.looksAt = nil
        return false
    end

    -- does it look at them, and for how long?
    local foes, mates = { p }, toSpare(player, d, info, p, reach)
    for _, other in ipairs(player:getNotorietyList()) do
        local whom = fightable(other) and other:getID() ~= id and other:isEngaged() and other:getTarget() or nil
        if whom and whom:getID() == player:getID() and dist(other:getPos(), d.client) <= TURN.AROUND then
            foes[#foes + 1] = other:getPos()
        end
    end

    if exposed(foes, mates) == 0 then
        d.looksAt = nil
        return false
    end

    d.looksAt = d.looksAt or d.now
    if
        d.now - d.looksAt < (walks == 0 and TURN.FIRST or TURN.AGAIN) or
        still or
        ACTS[player:getCurrentAction()] or
        bound(mob) or
        BUSY[mob:getCurrentAction()] or
        mob:getCurrentAction() == xi.action.category.MOBABILITY_USING
    then
        return false
    end

    for _, member in pairs(player:getPartyWithTrusts()) do
        if member:hasStatusEffect(xi.effect.TRICK_ATTACK) then -- (it needs him where he is)
            return false
        end
    end

    local place = farSide(player, d, foes, mates, p, reach)
    d.looksAt   = nil
    if not place then
        d.turnAt = d.now + TURN.PAUSE
        return false
    end

    d.walks[id]     = walks + 1
    d.way, d.search = nil, nil
    d.trip          = { id = id, place = place, from = p, since = d.now }
    print(string.format('[autoplay] %s turns %s %d away from the party, from %.1f %.1f to %.1f %.1f', player:getName(), mob:getName(), id,
        d.client.x, d.client.z, place.x, place.z))
    return goRound(player, d, mob, p, still)
end

local function fight(player, d, info, mob, still)
    local p, id = mob:getPos(), mob:getID()
    if not d.target or d.target.id ~= id then
        d.target, d.way, d.search, d.chasing = { id = id, targid = mob:getTargID() }, nil, nil, false
    end

    d.fighting = mob:isEngaged()
    d.idleAt   = d.now
    d.sitAt    = d.now + SIT_SECS
    d.points   = 0
    if player:hasStatusEffect(xi.effect.HEALING) then
        player:delStatusEffect(xi.effect.HEALING)
    end

    -- (first a look for the way when a zone line is in between: it may stand past that)
    local reach   = player:getMeleeRange(mob)
    local engaged = player:isEngaged() and player:getTarget() or nil
    if
        (not engaged or engaged:getID() ~= id) and
        (d.way or dist(d.client, p) <= reach or not d.map:barred(d.client, p)) and
        d.now >= d.engageAt and
        player:checkDistance(mob) < 28
    then
        d.engageAt = d.now + 1.6
        player:engage(d.target.targid)
    end

    drift(d, p)
    if walkHome(player, d, info, mob, still) then
        d.trip, d.chasing = nil, false
        return
    end

    -- (an error in there ends the turning, not the fight)
    local fine, turns = pcall(turnAway, player, d, info, mob, still)
    if not fine then
        print(string.format('[autoplay] ERROR %s (it goes on without turning the monster away)', (tostring(turns):gsub('%%', ''))))
        d.noTurn, d.trip, d.way, d.search = true, nil, nil, nil
    elseif turns then
        d.chasing = false
        return
    end

    local goal, runs = aim(d, p)
    local stop       = runs and 0.5 or math.max(0.8, reach - 2.2)
    local far        = dist(d.at, goal)
    d.chasing        = runs or far > reach - 0.4 or d.chasing and far > stop + 0.1
    if d.chasing and not still then
        local helps    = victim(player, mob) ~= nil
        local on, line = walk(player, d, goal, stop, reach - 0.4, helps and FAR_WAY or reach - 0.4)
        if on then
            d.chasing = not line
            if line and dist(d.at, p) > reach - 0.4 then -- (at the end of the way, and that is not near enough)
                if not runs then
                    return noWay(player, d, mob, helps)
                end

                d.target.plain = d.now + PLAIN_SECS
            end
        elseif line then
            d.past[id], d.target = { at = p, from = d.now + PAST_WAIT, till = d.now + PAST_SECS }, nil
            if not d.saidPast and mob:isEngaged() then
                d.saidPast = true
                say(player, '%s is past a zone line. Auto-play does not go there, it waits on this side.', (mob:getName():gsub('_', ' ')))
            end

            return
        elseif runs then
            d.target.plain = d.now + PLAIN_SECS
        else
            return noWay(player, d, mob, helps)
        end
    end

    -- it came so close that they stand in each other: a step back, or he has it behind him and does not see it
    local gap = dist(d.client, p)
    if
        gap < TOO_CLOSE and
        not runs and
        not still and
        d.moved < 0.3 and
        d.now >= d.backAt
    then
        local size = gap > 0.05 and 1.5 / gap or 0
        local away = { x = d.client.x + (d.client.x - p.x) * size, y = d.client.y, z = d.client.z + (d.client.z - p.z) * size }
        if size == 0 then
            away.x = away.x + 1.5
        end

        d.backAt = d.now + 3
        d.at     = d.map:along(d.client, away, 1.5)
        d.at.rot = d.client.rot
    end

    -- (from where the client is: that is the place the server looks from)
    if gap < 10 and gap > 0.05 then
        d.at.rot = bearing(d.client, p)
    end
end

-- nothing to fight. Is the party still fighting something that he only cannot reach? Then he stands by, else he goes home
local function standsBy(player, d, info)
    local by = false
    eachFoe(player, d, function(mob)
        local why = against(player, d, info, mob)
        if why == NO_WAY and victim(player, mob) then
            by = true
        elseif why and why ~= 'still being pulled' and victim(player, mob) then
            note(player, d, mob, 'goes home', why)
        end
    end)

    return by
end

local function goHome(player, d, still)
    d.target, d.fighting, d.chasing = nil, false, false
    if player:isEngaged() then
        player:disengage()
    end

    if player:hasStatusEffect(xi.effect.HEALING) then
        d.sitAt = d.now + SIT_SECS
        if d.tired then
            rest(player, d)
        elseif not player:hasStatusEffect(xi.effect.LEAVEGAME) then -- (/logout sits down too)
            player:delStatusEffect(xi.effect.HEALING)
        end

        return
    elseif still then
        d.sitAt = d.now + SIT_SECS
        return
    elseif d.now - d.idleAt < LOOK_SECS then
        return
    end

    if dist(d.at, d.camp) > 0.3 then
        d.points = 0
        local on, line = walk(player, d, d.camp, 0, NEAR_LINE, 0.5)
        if not on or line then -- (on and line: you began right beside a zone line, and it does not go that near again)
            d.camp = { x = d.at.x, y = d.at.y, z = d.at.z, rot = line and d.camp.rot or d.at.rot }
        end

        if not on then
            say(player, 'No way back to the camp, so this place is the camp now.')
        end
    else
        d.way, d.at.rot = nil, d.camp.rot
        if d.tired then
            rest(player, d)
        end
    end
end

-- it fell: nothing to do until somebody raises it and you take the raise. Without the mode, so the client shows its menu
local function lie(player, d)
    if not d.fell then
        d.fell, d.target, d.fighting, d.chasing = true, nil, false, false
        d.way, d.search, d.busy, d.held         = nil, nil, nil, nil
        print(string.format('[autoplay] %s fell', player:getName()))
        say(player, 'You fell. Auto-play waits for a raise, taking it is up to you. Then it goes on.')
        if d.told then
            player:sendDebugPacket(Packets.status(player, false))
        end
    end

    if d.leaving or GetSystemTime() >= d.till then
        finish(player, d, d.leaving or 'the time is up')
    end
end

local function rise(player, d, p)
    d.fell    = nil
    d.at      = { x = p.x, y = p.y, z = p.z, rot = p.rot }
    d.idleAt  = d.now
    d.stallAt = d.now
    d.sitAt   = d.now + SIT_SECS
    d.stalls, d.strode, d.points, d.vainTill, d.waitTill = 0, 0, 0, 0, 0
    print(string.format('[autoplay] %s was raised', player:getName()))
end

local function tick(player, d)
    local now = os.clock() -- (real time on Windows, in steps of 1 ms)
    d.secs    = math.max(0, math.min(1, now - d.now))
    d.now     = now
    local p   = player:getPos()
    d.moved   = dist(p, d.client)
    d.client  = p

    if player:getZoneID() ~= d.zone then
        return finish(player, d, 'you left the area')
    elseif player:getHP() <= 0 or player:getAnimation() == xi.animation.DEATH then -- (also in the two seconds in which it gets up)
        return lie(player, d)
    elseif player:isDead() then -- (on its way over a zone line: the server calls that dead too. The new area ends it)
        return
    elseif d.fell then
        rise(player, d, p)
    end

    if not d.told then
        local done, why = d.map:index(200)
        if why then
            return finish(player, d, why)
        elseif done then
            d.told = true
            d.at   = { x = p.x, y = p.y, z = p.z, rot = p.rot }
        end

        return
    end

    if player:isCharmed() then -- (a monster's charm: the server really moves it, and says so itself)
        d.at, d.way, d.search = p, nil, nil
        return
    end

    if GetSystemTime() >= d.till then
        letGo(d, 'the time is up')
    elseif stalled(d) then
        letGo(d, 'your game does not follow')
    end

    local still = standing(player, d)
    if d.leaving then
        if not d.stopped then
            d.stopped, d.at = true, p
        elseif d.moved < 0.1 and dist(p, d.at) < 0.5 or now > d.leaveBy then
            return finish(player, d, d.leaving)
        end
    else
        if still then
            if not d.held then
                d.held, d.at, d.way, d.search = true, p, nil, nil
            end
        else
            d.held = nil
        end

        local info = xi.squad and xi.squad.campInfo and xi.squad.campInfo(player) or nil
        d.range    = info and info.fight or setting(player, 'AUTOPLAY_RANGE', RANGE)
        d.spot     = info and info.x and { x = info.x, y = info.y or d.camp.y, z = info.z } or d.camp
        d.tired    = tired(player, d, info)
        local mob  = choose(player, d, info)
        if mob then
            d.emptyAt = nil
            fight(player, d, info, mob, still)
        elseif standsBy(player, d, info) then
            d.idleAt, d.sitAt = now, now + SIT_SECS
        else
            goHome(player, d, still)
            tellIdle(player, d, info)
        end
    end

    d.count = d.count + 1
    player:sendDebugPacket(Packets.status(player, true))
    player:sendDebugPacket(Packets.place(player, d.at, d.count * 0x35, d.target and d.target.targid or 0))

    -- The server's own status message, without the mode, goes out right after this whenever his health, weapon or effects
    -- changed, so the mode would be off until the next tick. A function that is sent through the world server runs after it.
    SendLuaFuncStringToZone(d.zone, d.zone, string.format('xi.autoplay.again(%d)', d.id))
end

xi.autoplay.tick = tick

xi.autoplay.again = function(id)
    local d      = drives[id]
    local player = d and d.told and GetPlayerByID(id) or nil
    if
        player and
        player:getZoneID() == d.zone and
        not player:isDead() and
        not player:isCharmed()
    then
        player:sendDebugPacket(Packets.status(player, true))
    end
end

local function start(player, short)
    local id = player:getID()
    if drives[id] then
        return say(player, drives[id].leaving and 'Still switching off, a moment.' or 'It is on already.')
    elseif
        player:isDead() or
        player:isInEvent() or
        player:isCharmed() or
        player:inMogHouse() or
        player:hasStatusEffect(xi.effect.MOUNTED)
    then
        return say(player, 'Not now: stand on your own feet in the open first.')
    end

    local map, why = Nav.open(string.format('navmeshes/%s.nav', player:getZone():getName()))
    if not map then
        print(string.format('[autoplay] no walking map: %s', tostring(why)))
        return say(player, 'There is no walking map for this area, so it does not work here.')
    end

    map:keepOut(Exits[player:getZoneID()])
    local p, now, minutes = player:getPos(), os.clock(), player:getCharVar('AUTOPLAY_MINUTES')
    drives[id] =
    {
        id = id, zone = player:getZoneID(), map = map, camp = p, spot = p, client = p, at = p, now = now, till = limit(player),
        range = RANGE, skip = {}, why = {}, past = {}, noted = {}, blocked = {}, left = {},
        walks = {}, tellAt = 0, turnAt = 0, homeAt = 0, count = 0, moved = 0, preyAt = 0, engageAt = 0, backAt = 0, waitTill = 0, idleAt = now, stallAt = now, stalls = 0, strode = 0,
        sitAt = now + SIT_SECS, points = 0, gainAt = now, vainTill = 0,
    }

    player:addListener('TICK', 'AUTOPLAY', function(who)
        local d = drives[id]
        if d then
            local ok, problem = pcall(xi.autoplay.tick, who, d)
            if not ok then
                print(string.format('[autoplay] ERROR %s', (tostring(problem):gsub('%%', ''))))
                finish(who, d, 'something went wrong, see the server log')
            end
        end
    end)

    print(string.format('[autoplay] %s starts at %.1f %.1f %.1f in zone %d', player:getName(), p.x, p.y, p.z, player:getZoneID()))
    say(player, 'On %s, this is the camp. !letgo gives you your keys back.', minutes > 0 and string.format('for %d minutes', minutes) or 'until you end it')
    if not short then
        say(player, 'It fights on with little health, rests between fights, and waits for a raise after a death.')
    end

    if player:getCharVar('GAMBITS_ON') ~= 1 then
        say(player, 'Your gambits are off, so it only swings its weapon. (!gambits on)')
    end
end

local function status(player)
    local d    = drives[player:getID()]
    local mob  = d and d.target and player:getEntity(d.target.targid) or nil
    local what = 'Off.'
    if d then
        local does = 'waiting at the camp'
        if d.leaving then
            does = 'switching off'
        elseif d.fell then
            does = 'waiting for a raise'
        elseif mob then
            does = string.format('fighting %s', (mob:getName():gsub('_', ' ')))
        elseif player:hasStatusEffect(xi.effect.HEALING) then
            does = 'resting'
        end

        local left = d.till < math.huge and string.format(' for another %d minutes', math.ceil((d.till - GetSystemTime()) / 60)) or ''
        what = string.format('On%s, %s.', left, does)
    end

    local minutes = player:getCharVar('AUTOPLAY_MINUTES')

    say(player, '%s Range %d, levels %d to %d, %s. (!autoplay on | off | toggle | range | levels | minutes)', what, setting(player, 'AUTOPLAY_RANGE', RANGE),
        setting(player, 'AUTOPLAY_LOW', 1), setting(player, 'AUTOPLAY_HIGH', player:getMainLvl()),
        minutes > 0 and string.format('%d minutes', minutes) or 'no time limit')
    if d and d.told and not d.leaving and not d.fell and not mob then
        local info    = xi.squad and xi.squad.campInfo and xi.squad.campInfo(player) or nil
        local _, seen = prey(player, d)
        local why     = holds(player, d, info)
        say(player, 'It sees %s%s', inWords(d, seen), why and string.format(' %s', why) or '')
    end

    say(player, 'As the tank at a squad camp it turns the monster away from the party: %s. (!autoplay turn on | turn off)',
        d and d.noTurn and 'off after an error, see the server log' or player:getCharVar('AUTOPLAY_TURN') == 0 and 'on' or 'off')
end

local function stop(player)
    local d = drives[player:getID()]
    if not d then
        say(player, 'It is off already.')
    elseif d.leaving then
        say(player, 'Still switching off, a moment.')
    elseif d.told then
        say(player, 'Switching off, a moment.')
        letGo(d, 'you asked for it')
    else
        finish(player, d, 'you asked for it')
    end
end

-- one key for on and off. A key that is held down or pressed twice counts once
local function toggle(player)
    local id, now = player:getID(), os.clock()
    local last    = pressed[id] or -math.huge
    pressed[id]   = now
    if now - last < KEY_SECS then
        return
    elseif drives[id] then
        stop(player)
    elseif now - (ended[id] or -math.huge) < KEY_SECS then -- (meant to switch it off, a moment too late)
        say(player, 'It has just switched off. Press again to switch it on.')
    else
        start(player, true)
    end
end

local function allowed(player)
    if ALLOWED[player:getID()] == player:getName() then
        return true
    end

    say(player, 'Not switched on for this character.')
    return false
end

xi.module.registerCommand('autoplay',
{
    cmdprops  = { permission = 0, parameters = 's' },
    onTrigger = function(player, line)
        if not allowed(player) then
            return
        end

        local word, first, second = string.lower(line or ''):match('^%s*(%a*)%s*(%w*)%s*(%w*)')
        local a, b = tonumber(first), tonumber(second)
        if WORDS[word] == 'on' then
            return start(player)
        elseif WORDS[word] == 'off' then
            return stop(player)
        elseif WORDS[word] == 'toggle' then
            return toggle(player)
        elseif word == 'range' and a and a >= 5 and a <= MOST_RANGE then
            player:setCharVar('AUTOPLAY_RANGE', a)
        elseif word == 'minutes' and (first == 'off' or a and a >= 0 and a <= 600) then
            player:setCharVar('AUTOPLAY_MINUTES', a or 0)
            local d = drives[player:getID()]
            if d then
                d.till = limit(player)
            end
        elseif word == 'levels' and a and b and a >= 1 and a <= b and b <= 99 then
            player:setCharVar('AUTOPLAY_LOW', a)
            player:setCharVar('AUTOPLAY_HIGH', b)
        elseif word == 'levels' and first == 'off' then
            player:setCharVar('AUTOPLAY_LOW', 0)
            player:setCharVar('AUTOPLAY_HIGH', 0)
        elseif word == 'turn' and (first == 'on' or first == 'off') then
            player:setCharVar('AUTOPLAY_TURN', first == 'off' and 1 or 0)
        elseif word ~= '' then
            return say(player, '!autoplay on | off | toggle | range 5-80 | levels 3 8 | levels off | minutes 0-600 (0 or off: no limit) | turn on | turn off')
        end

        status(player)
    end,
})

xi.module.registerCommand('letgo',
{
    cmdprops  = { permission = 0, parameters = '' },
    onTrigger = function(player)
        if allowed(player) then
            stop(player)
        end
    end,
})

-- a new area or a new login is a new character for the server: the old drive is over, and the client knows no mode
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    local d      = drives[player:getID()]
    if d then
        d.told = nil
        finish(player, d, zoning and 'you changed the area' or 'you logged in again')
    end

    return result
end)

local settings = xi.settings.main
for content, names in pairs(NEAR_ABILITIES) do
    if
        content == '' or
        settings.RESTRICT_CONTENT == 0 or
        settings[string.format('ENABLE_%s', content)] ~= 0
    then
        for _, name in ipairs(names) do
            m:addOverride(string.format('xi.actions.abilities.%s.onAbilityCheck', name), function(player, target, ability)
                if
                    drives[player:getID()] and
                    target and
                    player:checkDistance(target) > ability:getRange() + player:getHitboxSize() + target:getHitboxSize()
                then
                    return xi.msg.basic.TOO_FAR_AWAY, 0
                end

                return super(player, target, ability)
            end)
        end
    end
end

return m
