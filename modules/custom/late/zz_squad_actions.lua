-----------------------------------
-- What your party does and what is done to it (written for Anil, 2026-12-29, coordinator issue 620). For Squad Watch, the page on his
-- phone: it draws the spells, weapon skills and abilities of a fight, the status icons, who rests, whom each
-- monster attacks, and the puller on his way.
--
-- At most once a second, and only when something changed, log/moves_<your name>.json is written over:
--   {"v":1,"start":1798393000,"now":1798393375120,"zone":145,
--    "pull":{"who":16002001,"way":"out","foe":17371513,"name":"Yagudo_Mendicant"},
--    "all":[{"id":1,"name":"Owl","mob":0,"rest":0,"fx":[{"id":40,"icon":40,"name":"PROTECT","flags":1,"until":1798395175120}]}],
--    "moves":[{"n":12,"at":1798393374800,"who":16002002,"name":"Gandalf","what":"spell","id":144,"called":"FIRE","skill":36,"element":1,
--              "cast":2000,"on":[[17371513,2,154]]}],
--    "beats":812,"ms":95}
--      start: when this file was loaded, in seconds. n runs from 1 since then
--      now, at, until: milliseconds of one clock (until 0: the effect has no end)
--      pull: nil without a squad camp or without a puller. way: "home", "out" or "back" (with a monster that is after the party)
--      all: you, the mates and the monsters on you, each with the effects that show an icon. rest: 1 for who
--      sits down to rest, 0 for who only stands. A monster that fights has "target":{"id":1,"name":"Owl"}, whom it attacks, with
--      "of" for the pet of that one. While it sleeps: the last one
--      what: "spell", "ws" (weapon skill), "ability", "mob" (a monster's move, also when a mate uses one) or "chain" (a skillchain:
--      id is its type, tier its level). on: who it reached, each as [id, message number, amount]
--      beats, ms: what this file has cost since the server started
-- It says what the server said, and the page decides how that looks. A reader may find the file half written and then has to look again.
--
-- It listens to the members and to the monsters they fight, and changes nothing in the game. An error ends in the log, never in a fight.
-- Lives in modules/custom/late so server updates keep it. Delete this file (and restart) to remove it.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('zz_squad_actions')

local PATH      = 'log/moves_%s.json' -- (relative to the server folder)
local KEEP      = 40       -- moves in the file: more than a full party and its monsters do between two looks of the page
local MOST      = 24       -- monsters that are listened to, as in zz_party_foes.lua
local MOST_FX   = 32       -- effects of one of them
local GAP       = 1000     -- milliseconds between two writings
local TOGETHER  = 500      -- a monster's move is told once for each it hits: within this time it is one move
local OFF       = 2000     -- how far the clock in milliseconds may be from the server's own
local CAMP_OUT  = 25       -- yalms from the camp at which you are out as the puller, and at which you are home again
local CAMP_HOME = 15
local BOT_ID    = 16000000 -- the world's bots have ids from here (when the server has no BotIsBot)
local MARK      = 'SQUAD_ACTIONS'
local WEAPON    = 255      -- the moves up to this number are the weapon skills

local started = GetSystemTime()
local reports = {} -- [char id] = what is known for that player's file
local casting = {} -- [entity id] = when its spell began
local count   = 0  -- moves since the start
local beats   = 0
local spent   = 0
local errorAt = 0
local clockAt = started * 1000 - os.clock() * 1000

-- names by number, each made at its first use
local books = {}
local function nameIn(book, enum, id)
    if not books[book] then
        books[book] = {}
        for name, number in pairs(enum or {}) do
            books[book][number] = name
        end
    end

    return books[book][id] or ''
end

local function millis()
    local clock, second = clockAt + os.clock() * 1000, GetSystemTime() * 1000
    if math.abs(clock - second) > OFF then
        clockAt = clockAt + second - clock
        clock   = second
    end

    return math.floor(clock)
end

local function guard(what, ...)
    local fine, problem = pcall(what, ...)
    if not fine and GetSystemTime() >= errorAt then
        errorAt = GetSystemTime() + 60
        print(string.format('[squadactions] ERROR %s', (tostring(problem):gsub('%%', ''))))
    end
end

local function isBot(player)
    if type(BotIsBot) == 'function' then
        return BotIsBot(player:getID())
    end

    return player:getID() >= BOT_ID
end

local function clean(name)
    return (tostring(name):gsub('[%c"\\]', ''))
end

-----------------------------------
-- the moves
-----------------------------------
local function known(id)
    for _, report in pairs(reports) do
        if report.known[id] then
            return true
        end
    end

    return false
end

-- into the file of everybody who has one of the two in his fight
local function keep(move, targetId)
    count  = count + 1
    move.n = count
    for _, report in pairs(reports) do
        if report.known[move.who] or report.known[targetId] then
            report.moves[#report.moves + 1] = move
            report.changed = true
            if #report.moves > KEEP then
                table.remove(report.moves, 1)
            end
        end
    end
end

local function newMove(actor, what, id, called)
    return { at = millis(), who = actor:getID(), name = clean(actor:getName()), what = what, id = id, called = clean(called), on = {} }
end

-- whom an action that is over reached: its target first, then those of the fight that are in it too
local function reached(move, target, action)
    local seen = {}
    local function look(id)
        local message = not seen[id] and action:getMsg(id) or nil
        seen[id] = true
        if message then
            move.on[#move.on + 1] = { id, message, action:getParam(id) }
        end
    end

    look(target:getID())
    for _, report in pairs(reports) do
        if report.known[move.who] or report.known[target:getID()] then
            for id in pairs(report.known) do
                look(id)
            end
        end
    end
end

local hear = {}

hear.MAGIC_START = function(caster)
    casting[caster:getID()] = millis()
end

hear.MAGIC_USE = function(caster, target, spell, action)
    if not target then
        return
    end

    local move   = newMove(caster, 'spell', spell:getID(), nameIn('spell', xi.magic.spell, spell:getID()))
    local began  = casting[move.who]
    move.skill   = spell:getSkillType()
    move.element = spell:getElement()
    move.cast    = began and move.at - began or 0
    casting[move.who] = nil
    reached(move, target, action)
    keep(move, target:getID())
end

hear.ABILITY_USE = function(user, target, ability, action)
    if not target then
        return
    end

    local move = newMove(user, 'ability', ability:getID(), ability:getName())
    reached(move, target, action)
    keep(move, target:getID())
end

-- a weapon skill is told once and is over. A monster's move is told for each it hits, before its message is in the action: that one
-- the skill itself has (a weapon skill has none, and asking it may be an error)
hear.WEAPONSKILL_USE = function(actor, target, skill, tp, action, damage)
    if not target then
        return
    end

    local id            = skill:getID()
    local asked, message = pcall(function()
        return skill:getMsg()
    end)

    if not asked or not message then
        local move = newMove(actor, 'ws', id, nameIn('ws', xi.weaponskill, id))
        reached(move, target, action)
        keep(move, target:getID())
        return
    end

    local who = actor:getID()
    local hit = { target:getID(), message, damage }
    for _, report in pairs(reports) do
        for i = #report.moves, 1, -1 do
            local last = report.moves[i]
            if last.who == who then
                if last.what == 'mob' and last.id == id and millis() - last.at < TOGETHER then
                    last.on[#last.on + 1] = hit
                    last.text = nil
                    for _, other in pairs(reports) do
                        other.changed = true
                    end

                    return
                end

                break
            end
        end
    end

    local called = id <= WEAPON and nameIn('ws', xi.weaponskill, id) or nameIn('mob', xi.mobSkill, id)
    local move   = newMove(actor, 'mob', id, called)
    move.on[1]   = hit
    keep(move, hit[1])
end

local function effectChanged(owner)
    for _, report in pairs(reports) do
        local one = report.known[owner:getID()]
        if one then
            one.look = 2 -- (twice: an effect that ends is still in the list until the next turn of its owner)
        end
    end
end

hear.EFFECT_GAIN = effectChanged
hear.EFFECT_LOSE = effectChanged

local function chained(actor, target, damage)
    local effect = target:getStatusEffect(xi.effect.SKILLCHAIN)
    if not effect or not (known(actor:getID()) or known(target:getID())) then
        return
    end

    local kind = effect:getPower()
    local move = newMove(actor, 'chain', kind, nameIn('chain', xi.skillchainType, kind))
    move.tier  = effect:getTier()
    move.on[1] = { target:getID(), 0, damage }
    keep(move, target:getID())
end

local function listen(entity)
    entity:setLocalVar(MARK, 1)
    for event, what in pairs(hear) do
        -- (a name for each event: a listener takes away every other one with its name)
        entity:addListener(event, string.format('%s_%s', MARK, event), function(...)
            guard(what, ...)
        end)
    end
end

-----------------------------------
-- once a second: who is in the fight, their effects and the puller
-----------------------------------
local function effectsOf(entity, now)
    local parts = {}
    for _, effect in pairs(entity:getStatusEffects() or {}) do
        local icon, id = effect:getIcon(), effect:getEffectType()
        if icon > 0 and id ~= xi.effect.SKILLCHAIN and #parts < MOST_FX then
            local left = effect:getTimeRemaining()
            parts[#parts + 1] = string.format('{"id":%d,"icon":%d,"name":"%s","flags":%.0f,"until":%.0f}', id, icon, nameIn('effect', xi.effect, id),
                effect:getEffectFlags(), effect:getDuration() > 0 and now + left or 0)
        end
    end

    return table.concat(parts, ',')
end

local function fight(player)
    local list, seen = {}, {}
    local zone       = player:getZoneID()

    local function add(entity, mob)
        local id = entity:getID()
        if not seen[id] then
            seen[id] = true
            list[#list + 1] = { id = id, entity = entity, mob = mob }
        end
    end

    local members = {}
    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if member:getZoneID() == zone then
            members[#members + 1] = member
            add(member, 0)
        end
    end

    local foes = 0
    local function foe(mob)
        if not mob or foes >= MOST or seen[mob:getID()] then
            return
        end

        if mob:isMob() and mob:isAlive() and mob:getAllegiance() ~= player:getAllegiance() then
            foes = foes + 1
            add(mob, 1)
        end
    end

    for _, member in ipairs(members) do
        foe(member:isEngaged() and member:getTarget() or nil)
        for _, mob in pairs(member:getNotorietyList() or {}) do
            if mob:isEngaged() then
                foe(mob)
            end
        end
    end

    return list, members
end

-- whom a monster attacks. (its target is kept by number and looked up at each question: who is gone is none)
local function targetOf(mob, members)
    local target = mob:isEngaged() and mob:getTarget() or nil
    if not target then
        return ''
    end

    local id     = target:getID()
    local member = members[id] and members[id].mob == 0
    local master = not member and target:getMaster() or nil

    return string.format('"target":{"id":%d,"name":"%s"%s},', id, clean(target:getName()), master and string.format(',"of":%d', master:getID()) or '')
end

local function pullOf(player, members, report)
    local camp = xi.squad and xi.squad.campInfo and xi.squad.campInfo(player) or nil
    if not camp then
        return 'null'
    end

    local who, way
    local mate = camp.puller or 0
    local foe  = camp.state == 'pulling' and camp.targetEnt or nil
    if mate == 0 and not camp.pullerBot then
        local far = math.sqrt((player:getXPos() - camp.x) ^ 2 + (player:getZPos() - camp.z) ^ 2)
        report.out = far > (report.out and CAMP_HOME or CAMP_OUT)
        who = player:getID()
        foe = report.out and player:isEngaged() and player:getTarget() or nil
        way = report.out and 'out' or 'home'
    else
        for _, member in ipairs(members) do
            local pulls = mate == 0 and member:getID() == camp.pullerBot
            if mate ~= 0 then
                pulls = member:getLocalVar('SQUAD_ID') == mate
            end

            if pulls then
                who = member:getID()
                way = camp.state == 'pulling' and 'out' or 'home'
                if way == 'out' and member:getLocalVar('SQUAD_PULL_PHASE') == 2 then
                    way = 'back'
                end
            end
        end
    end

    if not who then
        return 'null'
    end

    if not foe then
        return string.format('{"who":%d,"way":"%s"}', who, way)
    end

    if foe:isAlive() and foe:isEngaged() then
        way = 'back'
    end

    return string.format('{"who":%d,"way":"%s","foe":%d,"name":"%s"}', who, way, foe:getID(), clean(foe:getName()))
end

local function textOf(move)
    if not move.text then
        local on = {}
        for i, hit in ipairs(move.on) do
            on[i] = string.format('[%d,%d,%d]', hit[1], hit[2], hit[3] or 0)
        end

        local more = ''
        if move.what == 'spell' then
            more = string.format('"skill":%d,"element":%d,"cast":%d,', move.skill, move.element, move.cast)
        elseif move.what == 'chain' then
            more = string.format('"tier":%d,', move.tier)
        end

        move.text = string.format('{"n":%d,"at":%.0f,"who":%d,"name":"%s","what":"%s","id":%d,"called":"%s",%s"on":[%s]}', move.n, move.at,
            move.who, move.name, move.what, move.id, move.called, more, table.concat(on, ','))
    end

    return move.text
end

local function write(player, report, now)
    local all, moves = {}, {}
    for i, one in ipairs(report.list) do
        all[i] = string.format('{"id":%d,"name":"%s","mob":%d,"rest":%d,%s"fx":[%s]}', one.id, one.name, one.mob, one.rest, one.target, one.fx)
    end

    for i, move in ipairs(report.moves) do
        moves[i] = textOf(move)
    end

    local out = io.open(string.format(PATH, player:getName()), 'w')
    if out then
        out:write(string.format('{"v":1,"start":%d,"now":%.0f,"zone":%d,"pull":%s,"all":[%s],"moves":[%s],"beats":%d,"ms":%d}\n', started, now,
            player:getZoneID(), report.pull, table.concat(all, ','), table.concat(moves, ','), beats, math.floor(spent * 1000 + 0.5)))
        out:close()
    end

    report.changed = false
    report.wrote   = now
end

local function beat(player, report)
    local now           = millis()
    local list, members = fight(player)
    local before        = report.known
    local ids           = {}
    report.known, report.list = {}, list
    for i, one in ipairs(list) do
        local old = before[one.id]
        one.name  = old and old.name or clean(one.entity:getName())
        one.look  = old and old.look or 1
        one.fx    = old and old.fx or ''
        one.rest  = one.entity:getAnimation() == xi.animation.HEALING and 1 or 0
        -- (the members come first in the list, so they are known by now)
        one.target = one.mob == 1 and targetOf(one.entity, report.known) or ''
        report.changed = report.changed or old and (old.rest ~= one.rest or old.target ~= one.target)
        -- (a mate that is called again, or a monster that comes back, has the same id and no mark)
        if one.id ~= report.id and one.entity:getLocalVar(MARK) == 0 then
            listen(one.entity)
            one.look = 1
        end

        if one.look > 0 then
            one.look = one.look - 1
            local fx = effectsOf(one.entity, now)
            report.changed = report.changed or fx ~= one.fx
            one.fx = fx
        end

        one.entity = nil -- (it may be gone by the next look)
        report.known[one.id] = one
        ids[i] = one.id
    end

    local who, pull = table.concat(ids, ' '), pullOf(player, members, report)
    report.changed = report.changed or who ~= report.who or pull ~= report.pull
    report.who, report.pull = who, pull
    beats = beats + 1
end

local function turn(player, report)
    local second = GetSystemTime()
    local due    = second ~= report.second
    if not due and not report.changed then
        return
    end

    local began = os.clock()
    if due then
        report.second = second
        beat(player, report)
    end

    local now = millis()
    if report.changed and math.abs(now - report.wrote) >= GAP then
        write(player, report, now)
    end

    spent = spent + os.clock() - began
end

-- (the ticks of the character and not a timer: leaving a battlefield clears the timers)
m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    guard(function()
        if isBot(player) then
            return
        end

        local id     = player:getID()
        local old    = reports[id]
        local report = { id = id, known = {}, list = {}, moves = old and old.moves or {}, pull = 'null', who = '', wrote = 0, changed = true }
        reports[id]  = report
        -- (his own listeners now and not in a tick: nothing may be added to him while one of his is running)
        listen(player)
        player:addListener('TICK', MARK, function(who)
            guard(turn, who, report)
        end)
    end)

    return result
end)

m:addOverride('xi.combat.skillchain.calculateSkillchainDamage', function(actor, target, baseDamage)
    local damage = super(actor, target, baseDamage)
    guard(chained, actor, target, damage)

    return damage
end)

return m
