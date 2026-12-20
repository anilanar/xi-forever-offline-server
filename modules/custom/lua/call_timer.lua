-----------------------------------
-- The call/death timer (2026-12-19, the owner's call/death timer decisions)
--
-- One wait for calling and for falling, for every member that comes to you as a character: a New squadmate (its body),
-- a recruited bot player and a bot player you invited. Classic squadmates (Trusts) keep their own call timer and fall
-- wait in squad.lua (callWithCooldown, xi.squad.fallenWait), unchanged.
--   * The launcher's "Call/death timer" (squad_config.lua call_cooldown_min, 0-30 minutes, default 5): a member comes to
--     you no sooner than that after the LATER of its last call and its fall. A Raise ends the fall part at once.
--   * A fallen member never comes back while you, your party or your alliance fight (also at 0 minutes: 0 means "no
--     wait once the fight is over").
--   * Iron, Steel and Silver ([HC]Mode 1-3) always wait T.HC_FALL_S after a fall, whatever the timer says, in towns too.
--   * Towns (zones of type city): no timer, and entering one ends every running timer (late/call_timer_town.lua), but
--     not the Hardcore fall wait.
--   * A bot player invited in the field takes the timer to arrive (travel time); one already in your area walks to you,
--     untimed; in a town it comes at once (bots.lua joinAskedParty, alliance_form.lua summon: T.arrive).
--
-- Where the times are kept (all os.time(), 0 = none):
--   a squad row (a New squadmate): on its owner, SQUAD_CALLED_<mate id> and SQUAD_FELL_<mate id> (the names Classic uses:
--     the Squads menu and clock_guard.lua read them);
--   any other member (a recruited or invited bot player): on the bot's own character, [Bot]CalledAt and [Bot]FellAt
--     (read and written while it is offline too: GetCharVar / SetCharVar by id).
--   The moment an away bot comes back to you stays [Bot]BackAt (bots.lua backReady, the zone follow).
--
-- A library: loaded with require('modules/custom/lua/call_timer') by the files that use it (one copy), not through
-- init.txt. Reads squad_config.lua at most every T.CONFIG_EVERY seconds.
-----------------------------------
xi = xi or {}
xi.callTimer = xi.callTimer or {}
local T = xi.callTimer

T.HC_FALL_S    = 120 -- Iron, Steel, Silver: the wait after a fall, at the least (the old SQUAD_FALLEN_WAIT_MIN default)
T.MAX_MIN      = 30
T.DEFAULT_MIN  = 5
T.CONFIG       = 'modules/custom/lua/squad_config'
T.CONFIG_EVERY = 10
T.BOT_CALLED   = '[Bot]CalledAt'
T.BOT_FELL     = '[Bot]FellAt'
T.BOT_BACK     = '[Bot]BackAt'
T.BOT_TRIP     = '[Bot]JobTrip'  -- (bot_job_request.lua) the [Bot]BackAt of a job-change trip: a town does not end it
T.HOME_TRIP    = '[Bot]HomeTrip' -- 1 while a fallen member is on its way to its Home Point (Dynamis: late/dynamis_squad_mates.lua)
T.DEAD_IN      = 'CT_DEAD_IN'     -- local var: 1 on a member that logged in dead, until it stands (late/call_timer_town.lua)
T.FIGHT_HOLD_S = 1800

local cache = { at = nil, sec = nil }

-- the launcher's call/death timer, in seconds, without the town rule (a bot's job trip is travel even from a town)
T.baseSeconds = function()
    local now = os.time()
    if cache.sec ~= nil and cache.at ~= nil and now >= cache.at and now - cache.at < T.CONFIG_EVERY then
        return cache.sec
    end

    local ok, c = pcall(function()
        package.loaded[T.CONFIG] = nil
        return require(T.CONFIG)
    end)
    local minutes = ok and type(c) == 'table' and tonumber(c.call_cooldown_min) or T.DEFAULT_MIN
    cache.at, cache.sec = now, math.max(0, math.min(T.MAX_MIN, minutes)) * 60
    return cache.sec
end

-- (tests, or the launcher wrote a new value) read squad_config.lua again at the next look
T.forget = function()
    cache.at, cache.sec = nil, nil
end

-- is the player in a town (a zone of type city: the capitals, Jeuno, Selbina, Mhaura, Norg, Kazham, Rabao ...)?
T.inTown = function(player)
    local ok, mask = pcall(function()
        return player:getZone():getTypeMask()
    end)

    if not ok or type(mask) ~= 'number' then
        return false
    end

    local city = type(xi.zoneType) == 'table' and tonumber(xi.zoneType.CITY) or 1
    return bit.band(mask, city) ~= 0
end

-- the timer for this player: 0 in a town
T.seconds = function(player)
    if player ~= nil and T.inTown(player) then
        return 0
    end

    return T.baseSeconds()
end

-- Iron, Steel or Silver ([HC]Mode 1-3, modules/custom/late/hardcore.lua), or a Randomized character made with permadeath
-- ([HC]Mode 4 with [HC]Perma 1: it "falls like Silver"; the owner, 2026-12-19)
T.hardcore = function(player)
    local ok, mode = pcall(player.getCharVar, player, '[HC]Mode')
    mode = ok and tonumber(mode) or 0
    if mode == 4 then
        local okP, perma = pcall(player.getCharVar, player, '[HC]Perma')
        return okP and tonumber(perma) == 1
    end

    return mode >= 1 and mode <= 3
end

-- the wait after a fall, for this player: the timer, at least T.HC_FALL_S for Iron, Steel, Silver and permadeath (in towns too)
T.fallSeconds = function(player)
    local wait = T.seconds(player)
    if T.hardcore(player) then
        wait = math.max(wait, T.HC_FALL_S)
    end

    return wait
end

local function engaged(entity)
    local ok, busy = pcall(function()
        return entity:isEngaged()
    end)

    return ok and busy == true
end

-- the player fights, or anyone with the player in this area does: a squadmate's body, a bot player, a Trust, a member of
-- another party of the alliance
T.fighting = function(player)
    if player == nil then
        return false
    end

    if engaged(player) then
        return true
    end

    local okE, hate = pcall(function()
        return player:hasEnmity()
    end)

    if okE and hate == true then
        return true
    end

    local zone = player:getZoneID()
    for _, list in ipairs({ 'getAlliance', 'getPartyWithTrusts' }) do
        local ok, members = pcall(function()
            return player[list](player)
        end)

        for _, member in pairs(ok and type(members) == 'table' and members or {}) do
            local okZ, here = pcall(function()
                return member:getZoneID() == zone
            end)

            if okZ and here and engaged(member) then
                return true
            end
        end
    end

    return false
end

-- an id of a character, from a character or an id
local function idOf(member)
    if type(member) == 'number' then
        return member
    end

    local ok, id = pcall(function()
        return member:getID()
    end)

    return ok and tonumber(id) or nil
end

-- where this member's times are kept, for this player: { mate = squad row id } or { bot = character id, entity = the
-- character when it was given, read and written directly }.
-- member: { mate = id } / { bot = id } as they are, a character or a character id (a squadmate's body of this player is
-- its squad row: xi.v2.member.cardOf)
T.who = function(player, member)
    if type(member) == 'table' and (member.mate ~= nil or member.bot ~= nil) then
        return member
    end

    local id = idOf(member)
    if id == nil then
        return nil
    end

    local v2 = rawget(xi, 'v2')
    local members = type(v2) == 'table' and v2.member or nil
    if type(members) == 'table' and type(members.cardOf) == 'function' then
        local ok, mateId, ownerId = pcall(members.cardOf, id)
        if ok and mateId ~= nil and player ~= nil and ownerId == player:getID() then
            return { mate = mateId }
        end
    end

    return { bot = id, entity = type(member) ~= 'number' and member or nil }
end

-- a bot's own var, online or not
local function botVar(id, name)
    local bot = type(GetPlayerByID) == 'function' and GetPlayerByID(id) or nil
    if bot ~= nil then
        return tonumber(bot:getCharVar(name)) or 0
    end

    if type(GetCharVar) == 'function' then
        local ok, v = pcall(GetCharVar, id, name)
        return ok and tonumber(v) or 0
    end

    return 0
end

local function setBotVar(id, name, value)
    local bot = type(GetPlayerByID) == 'function' and GetPlayerByID(id) or nil
    if bot ~= nil then
        bot:setCharVar(name, value)
    elseif type(SetCharVar) == 'function' then
        pcall(SetCharVar, id, name, value)
    end
end

T.botVar, T.setBotVar = botVar, setBotVar

local function varNames(key)
    if key.mate ~= nil then
        return string.format('SQUAD_CALLED_%d', key.mate), string.format('SQUAD_FELL_%d', key.mate)
    end

    return T.BOT_CALLED, T.BOT_FELL
end

local function read(player, key, which)
    local called, fell = varNames(key)
    local name = which == 'call' and called or fell
    if key.mate ~= nil then
        return tonumber(player:getCharVar(name)) or 0
    end

    if key.entity ~= nil then
        return tonumber(key.entity:getCharVar(name)) or 0
    end

    return botVar(key.bot, name)
end

local function write(player, key, which, value)
    local called, fell = varNames(key)
    local name = which == 'call' and called or fell
    if key.mate ~= nil then
        player:setCharVar(name, value)
    elseif key.entity ~= nil then
        key.entity:setCharVar(name, value)
    else
        setBotVar(key.bot, name, value)
    end
end

-- -> seconds before this member may come to the player, and why: 'fight' (it fell, and the player, the party or the
-- alliance fights: seconds is at least 1), 'wait' (the timer runs), nil (it may come now). A fall whose wait is over is
-- forgotten here (as xi.squad.fallenWait did), so the fight rule holds only for a member that is still down or away.
T.left = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    if key == nil then
        return 0, nil
    end

    local now = os.time()
    local called, fell = read(player, key, 'call'), read(player, key, 'fall')
    local timer = T.seconds(player)
    local left = called > 0 and (called + timer - now) or 0
    if fell > 0 then
        local fellLeft = fell + T.fallSeconds(player) - now
        -- (the fight rule holds while its wait runs, and for T.FIGHT_HOLD_S after its fall: a member that came back clears its
        -- fall on arrival, T.arrived, so an old stamp of one that never came back does not hold it for ever)
        if (fellLeft > 0 or now - fell < T.FIGHT_HOLD_S) and T.fighting(player) then
            return math.max(1, left, fellLeft), 'fight'
        end

        if fellLeft <= 0 then
            write(player, key, 'fall', 0)
        end

        left = math.max(left, fellLeft)
    end

    left = math.max(0, left)
    return left, left > 0 and 'wait' or nil
end

-- when this member fell (os.time()), 0 when it is not down or waiting after a fall
T.fell = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    return key ~= nil and read(player, key, 'fall') or 0
end

-- the line for a member that cannot come yet, or nil
T.line = function(player, member, name)
    local left, why = T.left(player, member)
    if why == 'fight' then
        return string.format('%s fell in this fight and can\'t be called back until it is over. A Raise brings them back now.', tostring(name))
    elseif why == 'wait' then
        local key = T.who(player, member)
        local fell = key ~= nil and read(player, key, 'fall') or 0
        if fell > 0 then
            return string.format('%s is still recovering from the last fight: %d min %02d s left. A Raise brings them back now.',
                tostring(name), math.floor(left / 60), left % 60)
        end

        return string.format('%s is not ready to come out yet: %d min %02d s left.', tostring(name), math.floor(left / 60), left % 60)
    end

    return nil
end

-- the player called this member (it is on its way)
T.noteCall = function(player, member, at)
    local key = player ~= nil and T.who(player, member) or nil
    if key ~= nil then
        write(player, key, 'call', at or os.time())
    end
end

-- this member fell. An older fall that is still waiting is kept: a body that logged out dead and logs in dead is the same
-- fall, not a new one
T.noteFall = function(player, member, at, bot)
    local key = player ~= nil and T.who(player, member) or nil
    if key == nil then
        return
    end

    -- (review) it logged in dead (late/call_timer_town.lua marks that, T.DEAD_IN): the fall it logged out with, never a new one
    local body = bot
    if body == nil and type(member) ~= 'number' and not (type(member) == 'table' and (member.mate ~= nil or member.bot ~= nil)) then
        body = member
    end

    if body ~= nil then
        local okD, deadIn = pcall(body.getLocalVar, body, T.DEAD_IN)
        if okD and deadIn == 1 then
            return
        end
    end

    at = at or os.time()
    local old = read(player, key, 'fall')
    if old > 0 and old <= at and old + T.fallSeconds(player) > os.time() then
        return
    end

    write(player, key, 'fall', at)
end

-- (review) it is back with its player, whatever the way (a call, a Raise, its way back, a log in): its fall is over
T.arrived = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    if key ~= nil and read(player, key, 'fall') ~= 0 then
        write(player, key, 'fall', 0)
    end
end

-- a Raise (or its own Reraise) brought it up where it fell: the fall part ends
T.raised = function(player, member)
    local key = player ~= nil and T.who(player, member) or nil
    if key ~= nil then
        write(player, key, 'fall', 0)
    end
end

-- the real player this bot plays for: a squadmate's owner, else the first real player of its party or alliance
T.playerOf = function(bot)
    local v2 = rawget(xi, 'v2')
    local members = type(v2) == 'table' and v2.member or nil
    if type(members) == 'table' and type(members.heldBy) == 'function' then
        local ok, ownerId = pcall(members.heldBy, bot)
        local owner = ok and ownerId ~= nil and type(GetPlayerByID) == 'function' and GetPlayerByID(ownerId) or nil
        if owner ~= nil then
            return owner
        end
    end

    for _, list in ipairs({ 'getParty', 'getAlliance' }) do
        local ok, people = pcall(function()
            return bot[list](bot)
        end)

        for _, member in pairs(ok and type(people) == 'table' and people or {}) do
            local okP, real = pcall(function()
                return member:getObjType() == xi.objType.PC and not BotIsBot(member:getID())
            end)

            if okP and real then
                return member
            end
        end
    end

    -- (2026-12-19, soak) the moment a bot arrives in a new area its party is not linked again yet: the player it last
    -- played with, as its brain keeps it (bots.lua state, st.withName)
    local bots = rawget(xi, 'bots')
    if type(bots) == 'table' and type(bots.state) == 'function' and type(GetPlayerByName) == 'function' then
        local okS, st = pcall(function()
            return bots.state(bot:getID())
        end)

        local name = okS and type(st) == 'table' and st.withName or nil
        local player = name ~= nil and GetPlayerByName(name) or nil
        if player ~= nil then
            return player
        end
    end

    return nil
end

-- A bot player the player invited (or lined up) comes: -> 'town' (it comes at once), 'walk' (it is in the player's area:
-- it walks over, no timer) or 'travel' (its [Bot]BackAt is set: it arrives once the timer has run, bots.lua zone follow).
-- botZone: its area (an offline bot: where it logged out, BotList's zone). Its call is noted.
T.arrive = function(player, id, botZone)
    local now = os.time()
    local before = botVar(id, T.BOT_CALLED)
    T.noteCall(player, { bot = id }, now)
    if T.inTown(player) then
        -- (review) at once, but Iron, Steel, Silver and permadeath keep their fall wait in towns too (as T.clearAll does)
        local fell = botVar(id, T.BOT_FELL)
        local back = botVar(id, T.BOT_BACK)
        local floor = (T.hardcore(player) and fell > 0 and fell + T.HC_FALL_S > now) and fell + T.HC_FALL_S or 0
        if back ~= floor then
            setBotVar(id, T.BOT_BACK, floor)
        end

        return 'town'
    end

    if botZone ~= nil and tonumber(botZone) == player:getZoneID() then
        return 'walk'
    end

    -- (the same call tried again within a minute, as a line-up's log in is: its way is not made longer)
    local back = botVar(id, T.BOT_BACK)
    if before > 0 and now - before < 60 and back > now then
        T.noteCall(player, { bot = id }, before)
        return 'travel'
    end

    local at = now + T.seconds(player)
    if back < at then
        setBotVar(id, T.BOT_BACK, at)
    end

    return 'travel'
end

-- the bots with this player now (its party and alliance) and its recruits (squadmates' bodies and recruited bot players)
local function botsOf(player)
    local ids = {}
    for _, list in ipairs({ 'getParty', 'getAlliance' }) do
        local ok, people = pcall(function()
            return player[list](player)
        end)

        for _, member in pairs(ok and type(people) == 'table' and people or {}) do
            local okB, id = pcall(function()
                return member:getObjType() == xi.objType.PC and type(BotIsBot) == 'function' and BotIsBot(member:getID()) and member:getID() or nil
            end)

            if okB and id ~= nil then
                ids[id] = true
            end
        end
    end

    local recruits = rawget(xi, 'recruits')
    if type(recruits) == 'table' and type(recruits.loadState) == 'function' then
        local ok, state = pcall(recruits.loadState)
        for id, e in pairs(ok and type(state) == 'table' and state or {}) do
            if type(e) == 'table' and e.owner == player:getID() then
                ids[id] = true
            end
        end
    end

    return ids
end

-- (entering a town) every running timer of this player ends: the squad rows' call and fall times, and the call, fall and
-- way-back times of the bots with it and of its recruits. Iron, Steel and Silver keep their fall wait. -> how many ended
T.clearAll = function(player)
    local n = 0
    local hc = T.hardcore(player)
    local now = os.time()
    local okS, squad = false, nil
    if type(GetSquad) == 'function' then
        okS, squad = pcall(GetSquad, player:getID())
    end

    -- (Classic squadmates keep their own timers: only rows that come as New squadmates)
    local recruits = rawget(xi, 'recruits')
    local function comesNew(mate)
        local okN, yes = pcall(recruits.comesNew, player, mate)
        return okN and yes == true
    end

    for _, mate in ipairs(okS and type(squad) == 'table' and type(recruits) == 'table' and type(recruits.comesNew) == 'function' and squad or {}) do
        if type(mate) == 'table' and mate.id ~= nil and comesNew(mate) then
            local key = { mate = mate.id }
            if read(player, key, 'call') ~= 0 then
                write(player, key, 'call', 0)
                n = n + 1
            end

            local fell = read(player, key, 'fall')
            if fell ~= 0 and not (hc and fell + T.HC_FALL_S > now) then
                write(player, key, 'fall', 0)
                n = n + 1
            end
        end
    end

    for id in pairs(botsOf(player)) do
        local fell = botVar(id, T.BOT_FELL)
        local keepFall = hc and fell > 0 and fell + T.HC_FALL_S > now
        if botVar(id, T.BOT_CALLED) ~= 0 then
            setBotVar(id, T.BOT_CALLED, 0)
            n = n + 1
        end

        if fell ~= 0 and not keepFall then
            setBotVar(id, T.BOT_FELL, 0)
            n = n + 1
        end

        -- (its way back: at once, or for Iron, Steel and Silver at the end of the fall wait. The owner, 2026-12-19: not the
        -- way back of a job-change trip, bot_job_request.lua T.BOT_TRIP)
        local back = botVar(id, T.BOT_BACK)
        local target = keepFall and math.min(back, fell + T.HC_FALL_S) or 0
        if back > now and target ~= back and botVar(id, T.BOT_TRIP) ~= back then
            setBotVar(id, T.BOT_BACK, target)
            n = n + 1
        end
    end

    return n
end

return T
