-----------------------------------
-- Bot coach (written for Anil, 2026-12-13): the bot players in your party rethink their own Rule Sets (gambits) with
-- Claude, at the moments a real player would: when they join, after a death or a near wipe, in a new zone, every ~20
-- minutes of play, and when you ask them in party chat ("Gandalf, save MP for cures"). The gambit engine still runs
-- every action; Claude only edits each bot's rules between fights and says in party chat what it changed.
-- v2 (2026-12-13, Anil: "we rather need recipes"): Claude no longer writes rules. It gives each bot a ROLE (main tank,
-- off tank, healer, backup healer, nuker, debuffer, melee, ranged), tunes that role's few numbers and may add at most two
-- extra rules; bots_coach_recipes.lua builds the Rule Set from Anil's hand-tuned sets and checks the house rules and the
-- party as a whole. The role is also set as the bot's party role, so TANK / IN_ROLE_HEALER targets mean the right bot.
--
-- Pieces: this file (the logic, no globals), modules/custom/late/zz_bots_coach.lua (the !coach command, the per-player
-- tick, party chat), bots_coach_config.lua (settings, re-read every 10 s), and claude-bridge/coach.py on the PC, which
-- reads bots_coach_in.txt (one JSON request per line), asks Claude and writes bots_coach_out.txt ("<id><TAB><Lua table>").
--
-- HARD GUARANTEE: the coach writes only its own sets. C.writeSet / C.deleteSets are the only places that touch
-- squad_rulesets_data.lua; they change or remove a set only when it is that bot's coach set (coach = <bot id>,
-- id = coach.<bot id>.<job>, owner = you), and they compare every other set before and after and refuse to write if any
-- other set would change. Your sets, your squad's choices, other bots' sets, the Stock sets and bots_world_sets.lua are
-- never written. The set a bot started from is copied, never edited.
-- Cleanup: one coach set per bot and job, numbers NUM_BASE and up; kept KEEP_DAYS after its bot was last with you, at
-- most MAX_SETS at once (the one unused longest goes first); !coach clean deletes all of yours; locked ones stay.
-- Never put a percent sign in a print: the map log formatter drops the line.
-----------------------------------
local C = {}

C.IN_FILE     = 'modules/custom/lua/bots_coach_in.txt'
C.OUT_FILE    = 'modules/custom/lua/bots_coach_out.txt'
C.STATE_FILE  = 'modules/custom/lua/bots_coach_state.lua'
C.CONFIG      = 'modules/custom/lua/bots_coach_config'
C.STATE_FORMAT = 'xifo-coach-state'

C.DEFAULTS =
{
    MODEL = 'sonnet',        -- sonnet | opus | haiku (a player's !coach model wins)
    COOLDOWN = 180,          -- seconds between two rethinks of a party (an ask in party chat does not wait)
    REVIEW_EVERY = 1200,     -- a calm review after this many seconds of play ...
    REVIEW_MIN_FIGHTS = 3,   -- ... when at least this many fights happened since the last rethink
    NEAR_WIPE_HPP = 25,      -- the lowest party member's HP (in percent) that counts as a near wipe
    KEEP_DAYS = 7,           -- a coach set is deleted this many days after its bot was last in your party
    MAX_SETS = 12,           -- coach sets at most (the one unused longest is deleted first)
    NUM_BASE = 900,          -- coach sets take numbers from here ...
    NUM_TOP = 999,           -- ... to here
    CALLS_PER_HOUR = 30,     -- rethinks per hour per party at most
    FIGHTS_KEPT = 8,         -- fights sent along as what happened lately
    ANSWER_WAIT = 120,       -- seconds to wait for Claude before giving up on one rethink
    JOIN_SETTLE = 8,         -- seconds after a bot joins (more may follow) before the party rethinks
    ZONE_SETTLE = 20,        -- seconds after a zone change
    HISTORY = 5,             -- earlier versions kept per coach set (!coach undo)
    CHAT_KEPT = 8,           -- your recent party chat lines sent along
    FIX_ROUNDS = 1,          -- a rejected change goes back to Claude this many times with the problems
}

local deps = {}              -- R (squad_rulesets), St (squad_rulesets_store), P (bots_party), and the game's functions
local cfg, cfgAt = nil, 0
local leaders = {}           -- [player id] = per-party state (below)
local pending = {}           -- [request id] = { leaderId, kind, round, deadline, ctx }
local nextId = 0
local outOffset = nil
local polledAt = 0
local state = nil            -- the state file: coach sets' bookkeeping
local cleanedAt = 0

local function now()
    return deps.now and deps.now() or os.time()
end

local function say(player, text)
    text = string.gsub(tostring(text), '%%', ' pct')
    pcall(function()
        player:printToPlayer('[Coach] ' .. text, (xi and xi.msg and xi.msg.channel and xi.msg.channel.SYSTEM_3) or 29)
    end)
end

local function log(text)
    print('[coach] ' .. string.gsub(tostring(text), '%%', ' pct'))
end

function C.setup(d)
    for k, v in pairs(d) do
        deps[k] = v
    end

    -- (v2) the role recipes: the coach gives each bot a role and tunes its numbers; the rules come from there
    if deps.K == nil then
        local ok, K = pcall(require, 'modules/custom/lua/bots_coach_recipes')
        if ok and type(K) == 'table' then
            deps.K = K
        else
            print(string.format('[coach] the role recipes did not load: %s', string.gsub(tostring(K), '%%', ' pct')))
        end
    end
end

-- ---------------------------------------------------------------- settings
function C.config()
    if cfg and now() - cfgAt < 10 then
        return cfg
    end

    cfgAt = now()
    local merged = {}
    for k, v in pairs(C.DEFAULTS) do
        merged[k] = v
    end

    package.loaded[C.CONFIG] = nil
    local ok, data = pcall(require, C.CONFIG)
    package.loaded[C.CONFIG] = nil
    if ok and type(data) == 'table' then
        for k, v in pairs(data) do
            if C.DEFAULTS[k] ~= nil and type(v) == type(C.DEFAULTS[k]) then
                merged[k] = v
            end
        end
    end

    cfg = merged
    return cfg
end

-- ---------------------------------------------------------------- small helpers
local function copy(v)
    if type(v) ~= 'table' then
        return v
    end

    local out = {}
    for k, x in pairs(v) do
        out[k] = copy(x)
    end

    return out
end

local function try(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then
        return a
    end

    return nil
end

local function lower(s)
    return string.lower(tostring(s or ''))
end

local function jobName(id)
    return deps.R and deps.R.jobName(id) or tostring(id)
end

-- a JSON writer for the request file (arrays are tables with 1..n and nothing else)
local function jstr(s)
    s = tostring(s or '')
    s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('[%c]', ' ')
    return '"' .. s .. '"'
end

local function isArray(t)
    local n = #t
    local count = 0
    for _ in pairs(t) do
        count = count + 1
    end

    return count == n, n
end

local function json(v)
    local kind = type(v)
    if kind == 'table' then
        local arr, n = isArray(v)
        local parts = {}
        if arr and (n > 0 or next(v) == nil) then
            for i = 1, n do
                parts[i] = json(v[i])
            end

            return '[' .. table.concat(parts, ',') .. ']'
        end

        local keys = {}
        for k in pairs(v) do
            keys[#keys + 1] = tostring(k)
        end

        table.sort(keys)
        for _, k in ipairs(keys) do
            local x = v[k]
            if x == nil then
                x = v[tonumber(k)]
            end

            parts[#parts + 1] = jstr(k) .. ':' .. json(x)
        end

        return '{' .. table.concat(parts, ',') .. '}'
    elseif kind == 'number' then
        if v ~= v or v == math.huge or v == -math.huge then
            return '0'
        end

        return (v == math.floor(v)) and string.format('%d', v) or string.format('%.3f', v)
    elseif kind == 'boolean' then
        return v and 'true' or 'false'
    elseif v == nil then
        return 'null'
    end

    return jstr(v)
end
C.json = json

local function prettyName(e)
    -- (2026-12-13 fix) a player's or bot's own name; getPacketName only for monsters (it is empty for bots)
    local name = try(function()
        return e:getName()
    end)
    local isMob = try(function()
        return e:getObjType() == xi.objType.MOB
    end)
    if isMob then
        local packet = try(function()
            return e.getPacketName and e:getPacketName() or nil
        end)
        if packet and packet ~= '' then
            name = packet
        end
    end

    return (string.gsub(tostring(name or '?'), '_', ' '))
end

-- ---------------------------------------------------------------- the state file (coach sets' bookkeeping)
local function fs()
    return deps.fs or (deps.St and deps.St.fs)
end

function C.loadState()
    if state then
        return state
    end

    state = { format = C.STATE_FORMAT, version = 1, sets = {} }
    local f = fs()
    if f and f.exists(C.STATE_FILE) then
        local text = f.read(C.STATE_FILE)
        local data = text and deps.St.loadText(text, '=' .. C.STATE_FILE)
        if type(data) == 'table' and data.format == C.STATE_FORMAT and type(data.sets) == 'table' then
            state = data
        else
            log('bots_coach_state.lua could not be read; starting a new one (the old file is kept as .bad)')
            if text then
                f.write(C.STATE_FILE .. '.bad', text)
            end
        end
    end

    return state
end

function C.saveState()
    local f = fs()
    if not f or not state then
        return false
    end

    local ok, text = pcall(function()
        return 'return ' .. deps.St.valueText(state) .. '\n'
    end)
    if not ok then
        log('cannot save the state: ' .. tostring(text))
        return false
    end

    local tmp = C.STATE_FILE .. '.tmp'
    if not f.write(tmp, text) then
        return false
    end

    if f.replace then
        local done = f.replace(tmp, C.STATE_FILE)
        if done ~= nil then
            return done
        end
    end

    if f.exists(C.STATE_FILE) then
        f.remove(C.STATE_FILE)
    end

    return f.rename(tmp, C.STATE_FILE)
end

local function entryKey(botId, job)
    return string.format('%d:%s', botId, job)
end

function C.coachId(botId, job)
    return string.format('coach.%d.%s', botId, job)
end

-- the bookkeeping entry of a bot and job (made when asked to)
function C.entry(botId, job, make, ownerId, botName)
    local st = C.loadState()
    local key = entryKey(botId, job)
    local e = st.sets[key]
    if e == nil and make then
        e = { botId = botId, job = job, owner = ownerId, bot = botName, num = 0, orig = -1, lastUsed = now(), locked = false,
              history = {} }
        st.sets[key] = e
    end

    return e
end

-- ---------------------------------------------------------------- THE ONLY WRITERS of squad_rulesets_data.lua
local function isCoachSet(set, e)
    return type(set) == 'table' and set.coach == e.botId and set.id == C.coachId(e.botId, e.job) and set.owner == e.owner
end

local function othersText(raw, skip)
    local out = {}
    for i, set in ipairs(raw.sets) do
        if not skip[set] then
            out[#out + 1] = deps.St.valueText(set)
        end
    end

    return table.concat(out, '\n---\n')
end

local function freeNum(raw)
    local c = C.config()
    local used = {}
    for _, set in ipairs(raw.sets) do
        if type(set) == 'table' and type(set.num) == 'number' then
            used[set.num] = true
        end
    end

    for n = c.NUM_BASE, c.NUM_TOP do
        if not used[n] then
            return n
        end
    end

    return nil
end

-- Writes rules as e's coach set. Returns the set | nil, why. Never changes or removes any other set.
function C.writeSet(e, rules)
    local St, R = deps.St, deps.R
    St.recover()
    local raw, err = St.readRaw()
    if raw == nil then
        return nil, err
    end

    local set
    for _, s in ipairs(raw.sets) do
        if type(s) == 'table' and s.id == C.coachId(e.botId, e.job) then
            if not isCoachSet(s, e) then
                return nil, 'a set with the coach id is not this bot\'s coach set; nothing was written'
            end

            set = s
        end
    end

    local mine = {}
    if set then
        mine[set] = true
    end

    local before = othersText(raw, mine)
    if set == nil then
        local num = freeNum(raw)
        if num == nil then
            return nil, 'no free coach set number'
        end

        set = { format = St.SET_FORMAT, version = St.VERSION, num = num, id = C.coachId(e.botId, e.job), owner = e.owner,
                readonly = false, coach = e.botId }
        raw.sets[#raw.sets + 1] = set
        mine[set] = true
    end

    set.name = string.sub(string.format('Coach: %s %s', tostring(e.bot), e.job), 1, St.MAX_NAME or 24)
    set.job = e.job
    set.rules = copy(rules)

    local problems = R.setProblems(set)
    for _, other in ipairs(raw.sets) do
        if other ~= set and type(other) == 'table' and (other.num == set.num or other.id == set.id) then
            problems[#problems + 1] = 'num or id used by another set'
        end
    end

    if #problems > 0 then
        return nil, table.concat(problems, '; ')
    end

    if othersText(raw, mine) ~= before then
        return nil, 'guard: another set would change; nothing was written'
    end

    local ok, how = St.write(raw)
    if not ok then
        return nil, how
    end

    e.num = set.num
    return set
end

-- Removes the coach sets of these entries (one read, one write). Returns how many went | nil, why.
function C.deleteSets(entries)
    local St = deps.St
    St.recover()
    local raw, err = St.readRaw()
    if raw == nil then
        return nil, err
    end

    local drop = {}
    for _, set in ipairs(raw.sets) do
        for _, e in ipairs(entries) do
            if isCoachSet(set, e) then
                drop[set] = true
            end
        end
    end

    local before = othersText(raw, drop)
    local kept, gone = {}, 0
    for _, set in ipairs(raw.sets) do
        if drop[set] then
            gone = gone + 1
        else
            kept[#kept + 1] = set
        end
    end

    if gone == 0 then
        return 0
    end

    raw.sets = kept
    if othersText(raw, {}) ~= before then
        return nil, 'guard: another set would change; nothing was deleted'
    end

    local ok, how = St.write(raw)
    if not ok then
        return nil, how
    end

    return gone
end

-- the coach set of e as it is in the store now (nil when gone or changed into something else)
function C.currentSet(e)
    local raw = deps.St.readRaw()
    if raw == nil then
        return nil
    end

    for _, set in ipairs(raw.sets) do
        if isCoachSet(set, e) then
            return set
        end
    end

    return nil
end

-- ---------------------------------------------------------------- cleanup
-- inUse = { [entry key] = true } for bots in a coach party right now
function C.cleanup(inUse, force)
    local c = C.config()
    local st = C.loadState()
    if not force and now() - cleanedAt < 3600 then
        return 0
    end

    cleanedAt = now()
    local list, drop = {}, {}
    for key, e in pairs(st.sets) do
        if not (inUse and inUse[key]) and not e.locked then
            if now() - (e.lastUsed or 0) > c.KEEP_DAYS * 86400 then
                drop[#drop + 1] = key
            else
                list[#list + 1] = key
            end
        end
    end

    local total = 0
    for _ in pairs(st.sets) do
        total = total + 1
    end

    table.sort(list, function(a, b)
        return (st.sets[a].lastUsed or 0) < (st.sets[b].lastUsed or 0)
    end)
    local over = total - #drop - c.MAX_SETS
    for i = 1, math.min(math.max(over, 0), #list) do
        drop[#drop + 1] = list[i]
    end

    return C.dropEntries(drop)
end

function C.dropEntries(keys)
    local st = C.loadState()
    if #keys == 0 then
        return 0
    end

    local entries = {}
    for _, key in ipairs(keys) do
        entries[#entries + 1] = st.sets[key]
    end

    local gone, why = C.deleteSets(entries)
    if gone == nil then
        log('cleanup: ' .. tostring(why))
        return 0
    end

    for _, key in ipairs(keys) do
        st.sets[key] = nil
    end

    C.saveState()
    return #keys
end

-- ---------------------------------------------------------------- the party
local function isBot(e)
    return deps.botIsBot and deps.botIsBot(e:getID()) == true
end

-- the members in the player's zone: list of entities (the player first), and the bots among them
function C.party(player)
    local members, bots = { player }, {}
    local zone = try(function()
        return player:getZoneID()
    end)
    local party = try(function()
        return player:getParty()
    end) or {}
    for _, m in pairs(party) do
        if m:getID() ~= player:getID() and try(function()
            return m:getZoneID()
        end) == zone then
            members[#members + 1] = m
            if isBot(m) then
                bots[#bots + 1] = m
            end
        end
    end

    return members, bots
end

local function mOf(bot)
    return { job = bot:getMainJob(), level = bot:getMainLvl(), subJob = bot:getSubJob() or 0, subLevel = bot:getSubLvl() or 0,
             owner = bot }
end

-- the rules the bot runs now, to start its coach set from: { rules, source } (copies; ids made unique)
function C.baseRules(player, bot)
    local R = deps.R
    local job = jobName(bot:getMainJob())
    local e = C.entry(bot:getID(), job)
    local m = mOf(bot)
    local rules, source
    if e then
        local set = C.currentSet(e)
        if set then
            rules, source = copy(set.rules), string.format('its coach set %d', set.num)
        end
    end

    if rules == nil and deps.P and deps.P.tempOf then
        local num = deps.P.tempOf(bot)
        local set = num and R.load().byNum[num]
        if set and not (e and set.num == e.num) then
            rules, source = copy((R.usableRules(set, m))), string.format('your Rule Set %d (%s)', set.num, tostring(set.name))
        end
    end

    if rules == nil then
        local stock = R.stockSet(job)
        rules, source = stock and copy((R.usableRules(stock, m))) or {}, 'its own job rules (Stock)'
    end

    local seen, n = {}, 0
    for _, r in ipairs(rules) do
        n = n + 1
        if type(r.id) ~= 'string' or seen[r.id] then
            r.id = 'c' .. n
            while seen[r.id] do
                n = n + 1
                r.id = 'c' .. n
            end
        end

        seen[r.id] = true
    end

    return rules, source
end

-- ---------------------------------------------------------------- applying Claude's changes
local function ruleText(r)
    return (string.gsub(deps.St.valueText(r), '%s+', ' '))
end

-- a short line about a rule, for you
function C.describe(r)
    if type(r) ~= 'table' then
        return '?'
    end

    local conds = {}
    local list = r.conds or { r.cond, r.cond2 }
    for _, c in pairs(list) do
        if type(c) == 'table' then
            local arg = c[2]
            if type(arg) == 'table' then
                arg = arg.count or arg.effect or arg.family or arg.ecosystem or ''
            end

            conds[#conds + 1] = (c.of and (c.of .. ' ') or '') .. tostring(c[1]) .. (arg ~= nil and (' ' .. tostring(arg)) or '')
        end
    end

    local a = type(r.action) == 'table' and r.action or {}
    return string.format('%s%s -> %s %s', tostring(r.target), #conds > 0 and (' if ' .. table.concat(conds, ', ')) or '',
        tostring(a[1]), a[2] ~= nil and tostring(a[2]) or '')
end

-- every problem a coach set made of rules would have for this bot now (empty = fine)
function C.check(bot, job, rules)
    local R = deps.R
    local probe = { format = R.SET_FORMAT, version = R.VERSION, num = C.config().NUM_BASE, id = 'coach.check', name = 'check',
                    job = job, rules = rules }
    local problems = R.setProblems(probe)
    if bot then
        local m = mOf(bot)
        for _, r in ipairs(rules) do
            local ok, why = pcall(R.unusableReason, r, m)
            if ok and why ~= nil and why ~= 'off' then
                problems[#problems + 1] = string.format('rule %s: %s at level %d', tostring(r.id), why, m.level)
            elseif not ok then
                problems[#problems + 1] = string.format('rule %s: %s', tostring(r.id), tostring(why))
            end
        end
    end

    return problems
end

-- ---------------------------------------------------------------- roles (v2)
-- the party role the Gambits targets (TANK, IN_ROLE_HEALER ...) read for a bot in your party, as squad_jobs.lua J.setRole
-- keeps it for a bot: your SQUAD_PROLE_<bot id> and the bot's SQUAD_ROLE. The value it had before is kept for !coach off.
function C.setPartyRole(player, bot, e)
    local value = deps.K and deps.K.PARTY_ROLE[e.role or ''] or nil
    if value == nil then
        return
    end

    local var = string.format('SQUAD_PROLE_%d', bot:getID())
    if e.origRole == nil then
        e.origRole = tonumber(player:getCharVar(var)) or 0
    end

    player:setCharVar(var, value)
    bot:setLocalVar('SQUAD_ROLE', value)
end

-- the party role the bot had before the coach (!coach off, clean, undo to the start)
function C.restoreRole(player, bot, e)
    if e == nil or e.origRole == nil then
        return
    end

    player:setCharVar(string.format('SQUAD_PROLE_%d', bot:getID()), e.origRole)
    try(function()
        bot:setLocalVar('SQUAD_ROLE', e.origRole)
    end)
    e.origRole = nil
end

-- "HEALER: CURE_AT 75, CURE2_AT 35 ..." (only the numbers that differ from the role's defaults) + extra rules
function C.roleNotes(role, params, extras)
    local parts = {}
    for _, p in ipairs(deps.K.PARAMS[role] or {}) do
        local v = params and params[p[1]]
        if v ~= nil and v ~= p[2] then
            parts[#parts + 1] = string.format('%s %d', p[1], v)
        end
    end

    local text = string.format('%s%s', role, #parts > 0 and (': ' .. table.concat(parts, ', ')) or '')
    for _, x in ipairs(extras or {}) do
        text = string.format('%s | + %s', text, C.describe(x.rule))
    end

    return text
end

-- the rules of a role for this bot: the recipe + up to two extra rules ({ place = 'top'|'bottom', rule }), and every
-- problem they have (the game's checks and the house rules)
function C.buildFor(bot, job, role, params, extras)
    local K = deps.K
    local rules = K.build(deps.R, role, mOf(bot), params)
    local top = 0
    for i, x in ipairs(extras or {}) do
        local r = copy(x.rule)
        r.id, r.on = string.format('x%d', i), true
        if x.place == 'top' then
            top = top + 1
            table.insert(rules, top, r)
        else
            rules[#rules + 1] = r
        end
    end

    local problems = C.check(bot, job, rules)
    for _, p in ipairs(K.ruleProblems(role, job, rules)) do
        problems[#problems + 1] = p
    end

    return rules, problems
end

-- a bot's level changed (or it came back): its role's rules again, no Claude call (new spells and abilities come in)
function C.rebuild(player, bot, e)
    local job = jobName(bot:getMainJob())
    e.level = bot:getMainLvl()
    local rules, problems = C.buildFor(bot, job, e.role, e.params, e.extras)
    if #problems > 0 then
        log(string.format('%s: rebuild at level %d refused: %s', prettyName(bot), e.level, problems[1]))
        return false
    end

    local set, why = C.writeSet(e, rules)
    if set == nil then
        log(string.format('%s: rebuild not written: %s', prettyName(bot), tostring(why)))
        return false
    end

    C.use(player, bot, e)
    C.setPartyRole(player, bot, e)
    C.saveState()
    log(string.format('%s (%s%d) coach set %d rebuilt for its level: %s', prettyName(bot), job, e.level, set.num, e.role))
    return true
end

-- ---------------------------------------------------------------- per-party state
local function L(player)
    local id = player:getID()
    local ls = leaders[id]
    if ls == nil then
        ls = { bots = {}, fights = {}, events = {}, chat = {}, calls = {}, lastCall = 0, lastReview = now(), fightsSince = 0,
               dead = {} }
        leaders[id] = ls
    end

    return ls
end
C._leaders = leaders

local function addEvent(ls, ev)
    ev.t = ev.t or now()
    for _, old in ipairs(ls.events) do
        if old.type == ev.type and old.who == ev.who and ev.type ~= 'ask' then
            return
        end
    end

    ls.events[#ls.events + 1] = ev
end

function C.mode(player)
    return tonumber(try(function()
        return player:getCharVar('COACH_MODE')
    end)) or 0 -- 0 off, 1 dry run, 2 live
end

local MODELS = { 'sonnet', 'opus', 'haiku' }
function C.modelOf(player)
    local n = tonumber(try(function()
        return player:getCharVar('COACH_MODEL')
    end)) or 0
    return MODELS[n] or C.config().MODEL
end
C.MODELS = MODELS

-- ---------------------------------------------------------------- watching the party (once a second per coached player)
local function fightTrack(player, ls, members)
    local t = now()
    local engaged = false
    for _, m in ipairs(members) do
        if try(function()
            return m:isEngaged()
        end) then
            engaged = true
        end
    end

    local c = C.config()
    local f = ls.fight
    if engaged and f == nil then
        f = { t0 = t, mobs = {}, minHpp = {}, startMpp = {}, deaths = {}, nearWipe = false, last = t }
        for _, m in ipairs(members) do
            f.startMpp[prettyName(m)] = try(function()
                return m:getMPP()
            end)
        end

        ls.fight = f
    end

    if f then
        if engaged then
            f.last = t
        end

        local lowest = 101
        for _, m in ipairs(members) do
            local name = prettyName(m)
            local alive = try(function()
                return m:isAlive()
            end)
            local hpp = alive and (try(function()
                return m:getHPP()
            end) or 100) or 0
            if f.minHpp[name] == nil or hpp < f.minHpp[name] then
                f.minHpp[name] = hpp
            end

            if alive then
                lowest = math.min(lowest, hpp)
            end

            local foe = try(function()
                return m:getTarget()
            end)
            if foe and try(function()
                return foe:getObjType() == xi.objType.MOB
            end) then
                local id = foe:getID()
                if f.mobs[id] == nil then
                    f.mobs[id] = { name = prettyName(foe), lvl = try(function()
                        return foe:getMainLvl()
                    end) or 0 }
                    f.order = (f.order or 0) + 1
                    f.mobs[id].n = f.order
                end
            end
        end

        if lowest < c.NEAR_WIPE_HPP and not f.nearWipe then
            f.nearWipe = true
            addEvent(ls, { type = 'nearwipe', text = string.format('the lowest party member fell to %d pct HP', lowest) })
        end

        if not engaged and t - f.last >= 3 then
            local mobs = {}
            for _, info in pairs(f.mobs) do
                mobs[#mobs + 1] = info
            end

            table.sort(mobs, function(a, b)
                return a.n < b.n
            end)
            local endMpp = {}
            for _, m in ipairs(members) do
                endMpp[prettyName(m)] = try(function()
                    return m:getMPP()
                end)
            end

            local names = {}
            for i, info in ipairs(mobs) do
                if i <= 4 then
                    names[#names + 1] = string.format('%s Lv%d', info.name, info.lvl)
                end
            end

            local deaths = {}
            for name in pairs(f.deaths) do
                deaths[#deaths + 1] = name
            end

            table.sort(deaths)
            ls.fights[#ls.fights + 1] = { mobs = names, adds = math.max(#mobs - 1, 0), secs = f.last - f.t0, deaths = deaths,
                                          minHpp = f.minHpp, startMpp = f.startMpp, endMpp = endMpp, at = f.t0 }
            while #ls.fights > c.FIGHTS_KEPT do
                table.remove(ls.fights, 1)
            end

            ls.fightsSince = ls.fightsSince + 1
            ls.fight = nil
        end
    end

    -- deaths (in a fight or not)
    for _, m in ipairs(members) do
        local id = m:getID()
        local alive = try(function()
            return m:isAlive()
        end)
        if alive == false and not ls.dead[id] then
            ls.dead[id] = true
            local name = prettyName(m)
            if ls.fight then
                ls.fight.deaths[name] = true
            end

            addEvent(ls, { type = 'death', who = name, text = name .. ' died' })
        elseif alive then
            ls.dead[id] = nil
        end
    end

    return engaged
end

-- builds the request for this party and writes it. kind = 'coach' | 'fix'
function C.send(player, ls, members, bots, kind, extra)
    local c = C.config()
    nextId = nextId + 1
    local id = (now() % 100000) * 100 + (nextId % 100)
    local party, coached = {}, {}
    for _, m in ipairs(members) do
        -- (v2) a member that is not a bot of yours counts as a tank when its party role says so (you, a squad mate)
        local r = tonumber(try(function()
            return m:getLocalVar('SQUAD_ROLE')
        end)) or 0
        party[#party + 1] = {
            tank = (r == 1 or (r > 16 and r <= 47 and (r - 16) % 2 == 1)) or nil,
            name = prettyName(m), bot = m:getID() ~= player:getID() and isBot(m), you = m:getID() == player:getID(),
            job = jobName(m:getMainJob()), lvl = m:getMainLvl(),
            sub = (m:getSubJob() or 0) ~= 0 and jobName(m:getSubJob()) or '', subLvl = m:getSubLvl() or 0,
            hpp = try(function()
                return m:getHPP()
            end) or 0,
            mpp = try(function()
                return m:getMPP()
            end) or 0,
        }
    end

    -- (v2) each bot: its role now, its numbers, its extra rules and the roles its jobs can take; the roles' numbers once
    local K = deps.K
    local ctx = { bots = {} }
    local catalog, inCatalog = {}, {}
    for _, b in ipairs(bots) do
        local only = extra and extra.only
        if only == nil or only[prettyName(b)] then
            local job = jobName(b:getMainJob())
            local sub = (b:getSubJob() or 0) ~= 0 and jobName(b:getSubJob()) or ''
            local e = C.entry(b:getID(), job)
            local role = e and e.role or ''
            local source = role ~= '' and string.format('its coach set %d (role %s)', e.num, role) or select(2, C.baseRules(player, b))
            local extras = {}
            for _, x in ipairs(e and e.extras or {}) do
                extras[#extras + 1] = { place = x.place, rule = ruleText(x.rule) }
            end

            local roles = K.rolesFor(job, sub ~= '' and sub or nil)
            for _, rn in ipairs(roles) do
                if not inCatalog[rn] then
                    inCatalog[rn] = true
                    local params = {}
                    for _, pp in ipairs(K.PARAMS[rn]) do
                        params[#params + 1] = { key = pp[1], default = pp[2], low = pp[3], high = pp[4], what = pp[5] }
                    end

                    catalog[#catalog + 1] = { role = rn, text = K.ROLE_TEXT[rn], params = params }
                end
            end

            coached[#coached + 1] = { name = prettyName(b), job = job, lvl = b:getMainLvl(), sub = sub, subLvl = b:getSubLvl() or 0,
                                      source = source, role = role, params = e and e.role and e.params or nil, extras = extras,
                                      roles = roles, roleByYou = e and e.roleByYou or false,
                                      lastWhy = e and e.lastWhy or '', locked = e and e.locked or false }
            ctx.bots[prettyName(b)] = { id = b:getID(), job = job, role = role }
        end
    end

    local fights = {}
    for _, f in ipairs(ls.fights) do
        fights[#fights + 1] = f
    end

    local zone = try(function()
        return player:getZoneName()
    end) or ''
    -- (v2) a bot's role changes only when something happened that a real party would rethink roles for
    local allowRole = kind == 'fix'
    for _, ev in ipairs(ls.events) do
        if ev.type ~= 'review' then
            allowRole = true
        end
    end

    local req = { id = id, t = now(), kind = kind, model = C.modelOf(player), dry = C.mode(player) ~= 2,
                  maxExtras = 2, you = prettyName(player), zone = zone, party = party, bots = coached, roles = catalog,
                  allowRole = allowRole, fights = fights, events = ls.events, chat = ls.chat }
    if extra then
        req.problems, req.previous = extra.problems, extra.previous
    end

    local f = io.open(C.IN_FILE, 'a')
    if not f then
        log('cannot write ' .. C.IN_FILE)
        return nil
    end

    f:write(json(req) .. '\n')
    f:close()
    pending[id] = { leaderId = player:getID(), kind = kind, round = extra and extra.round or 0, deadline = now() + c.ANSWER_WAIT,
                    ctx = ctx, ask = false, allowRole = allowRole }
    for _, ev in ipairs(ls.events) do
        if ev.type == 'ask' then
            pending[id].ask = true
        end
    end

    ls.pending = id
    ls.events = {}
    ls.lastCall = now()
    ls.calls[#ls.calls + 1] = now()
    ls.fightsSince = 0
    ls.lastReview = now()
    return id
end

-- ---------------------------------------------------------------- answers
local function readAnswers()
    local f = io.open(C.OUT_FILE, 'r')
    if not f then
        outOffset = outOffset or 0
        return {}
    end

    local size = f:seek('end')
    if outOffset == nil or size < outOffset then
        outOffset = size
    end

    local out = {}
    if size > outOffset then
        f:seek('set', outOffset)
        local data = f:read('*a') or ''
        outOffset = size
        for line in data:gmatch('[^\n]+') do
            local id, body = line:match('^(%d+)\t(.*)$')
            id = tonumber(id)
            if id and pending[id] then
                local answer = deps.St.loadText('return ' .. body, '=coach answer')
                out[#out + 1] = { id = id, answer = type(answer) == 'table' and answer or { err = 'the answer could not be read' } }
            end
        end
    end

    f:close()
    return out
end

-- once a second (from any coached player's tick): answers that came in go to their party
function C.poll()
    if now() == polledAt then
        return
    end

    polledAt = now()
    for _, a in ipairs(readAnswers()) do
        local p = pending[a.id]
        pending[a.id] = nil
        local ls = leaders[p.leaderId]
        if ls then
            ls.pending = nil
            ls.answers = ls.answers or {}
            ls.answers[#ls.answers + 1] = { answer = a.answer, req = p }
        end
    end

    for id, p in pairs(pending) do
        if now() > p.deadline then
            pending[id] = nil
            local ls = leaders[p.leaderId]
            if ls then
                ls.pending = nil
            end

            log('no answer from coach.py in time (is the Claude bridge running?)')
        end
    end
end

local function chatLine(bot, text)
    text = string.gsub(tostring(text or ''), '%%', ' pct')
    text = string.gsub(text, '[%c]', ' ')
    if text == '' then
        return
    end

    local first, rest = text, nil
    if #text > 110 then
        local cut = text:sub(1, 110):match('^(.*[%.!?,;])%s') or text:sub(1, 110):match('^(.*)%s') or text:sub(1, 110)
        first, rest = cut, text:sub(#cut + 1):gsub('^%s+', ''):sub(1, 110)
    end

    if deps.botChat then
        deps.botChat(bot:getID(), first)
        if rest and rest ~= '' then
            bot:timer(2500, function(b)
                deps.botChat(b:getID(), rest)
            end)
        end
    end
end

-- (v2) a bot's answer -> { role, params, extras } or nil and why (nothing about the bot's rules yet)
local function readPick(entry, e, ctx, req, K)
    local role = string.upper(tostring(entry.role or ''))
    if role == '' or role == 'KEEP' then
        role = e and e.role or ''
    end

    if K.PARAMS[role] == nil then
        return nil, string.format('unknown role %s', tostring(entry.role))
    end

    local notes = {}
    local current = e and e.role or nil
    if e and e.roleByYou and role ~= current then
        notes[#notes + 1] = string.format('kept %s (you set it)', current)
        role = current
    elseif current and role ~= current and not req.allowRole then
        notes[#notes + 1] = string.format('kept %s (roles change only after a join, death, near wipe, zone or your ask)', current)
        role = current
    end

    local given = {}
    if current == role and e and type(e.params) == 'table' then
        for k, v in pairs(e.params) do
            given[k] = v
        end
    end

    local changedParams = false
    for k, v in pairs(type(entry.params) == 'table' and entry.params or {}) do
        if given[k] ~= v then
            changedParams = true
        end

        given[k] = v
    end

    -- (no flip-flopping: the same role's numbers change at most every 10 minutes, unless something happened)
    if changedParams and current == role and not req.allowRole and e and e.paramsAt and now() - e.paramsAt < 600 then
        notes[#notes + 1] = 'kept its numbers (changed less than 10 minutes ago)'
        given = copy(e.params)
    end

    local params, clamped = K.params(role, given)
    for _, n in ipairs(clamped) do
        notes[#notes + 1] = n
    end

    local extras, bad = {}, {}
    local list = entry.extras
    if list == nil or list == 'keep' then
        list = e and current == role and e.extras or {}
    end

    for i, x in ipairs(type(list) == 'table' and list or {}) do
        if i > (req.maxExtras or 2) then
            bad[#bad + 1] = string.format('at most %d extra rules', req.maxExtras or 2)
            break
        elseif x.bad then
            bad[#bad + 1] = string.format('extra %d: %s', i, tostring(x.bad))
        elseif type(x.rule) ~= 'table' then
            bad[#bad + 1] = string.format('extra %d: the rule is missing', i)
        else
            extras[#extras + 1] = { place = x.place == 'top' and 'top' or 'bottom', rule = copy(x.rule) }
        end
    end

    return { role = role, params = params, extras = extras, notes = notes, bad = bad }
end

-- puts one answer to work. Returns problems for a fix round: { [bot name] = { problems, previous } } or nil
function C.apply(player, ls, members, bots, item)
    local answer, req = item.answer, item.req
    local c = C.config()
    local K = deps.K
    if answer.err then
        say(player, 'no rethink this time: ' .. tostring(answer.err))
        return nil
    end

    if K == nil then
        say(player, 'the role recipes (bots_coach_recipes.lua) are missing; nothing changed.')
        return nil
    end

    local live = C.mode(player) == 2
    local byName, jobCount = {}, {}
    for _, b in ipairs(bots) do
        byName[lower(prettyName(b))] = b
        local job = lower(jobName(b:getMainJob()))
        jobCount[job] = (jobCount[job] or 0) + 1
    end

    -- (a model that names a bot by its job, "WHM10", still reaches it when that job is there once)
    for _, b in ipairs(bots) do
        local job = lower(jobName(b:getMainJob()))
        if jobCount[job] == 1 then
            byName[job] = byName[job] or b
            byName[string.format('%s%d', job, b:getMainLvl())] = byName[string.format('%s%d', job, b:getMainLvl())] or b
        end
    end

    -- 1. every bot's pick, its rules and their problems
    local picks, fixes = {}, nil
    local function refuse(bot, problems, raw)
        if (req.round or 0) < c.FIX_ROUNDS then
            fixes = fixes or {}
            fixes[prettyName(bot)] = { problems = problems, previous = raw or '' }
        else
            say(player, string.format('%s keeps its rules: the change did not pass the checks (%s).', prettyName(bot), problems[1]))
            log(string.format('%s: change refused: %s', prettyName(bot), table.concat(problems, '; ')))
        end
    end

    for _, entry in ipairs(type(answer.bots) == 'table' and answer.bots or {}) do
        local bot = byName[lower(entry.name)]
        local ctx = bot and req.ctx.bots[prettyName(bot)]
        if bot and ctx and ctx.id == bot:getID() then
            local job = jobName(bot:getMainJob())
            local e = C.entry(bot:getID(), job)
            local pick = { bot = bot, job = job, entry = entry, e = e }
            picks[#picks + 1] = pick
            if e and e.locked then
                pick.skip = string.format('%s is locked (!coach unlock %s): its rules stay.', prettyName(bot), prettyName(bot))
            elseif job ~= ctx.job then
                pick.skip = prettyName(bot) .. ' changed jobs meanwhile; its rules stay.'
            else
                local p, why = readPick(entry, e, ctx, req, K)
                if p == nil then
                    refuse(bot, { why }, entry.raw)
                    pick.skip = ''
                else
                    pick.p = p
                    local sub = (bot:getSubJob() or 0) ~= 0 and jobName(bot:getSubJob()) or nil
                    local problems = {}
                    for _, b in ipairs(p.bad) do
                        problems[#problems + 1] = b
                    end

                    if not K.fits(p.role, job, sub) then
                        problems[#problems + 1] = string.format('%s (%s%s) cannot be %s; it can be %s', prettyName(bot), job,
                            sub and ('/' .. sub) or '', p.role, table.concat(K.rolesFor(job, sub), ', '))
                    end

                    local rules, rp = C.buildFor(bot, job, p.role, p.params, p.extras)
                    for _, x in ipairs(rp) do
                        problems[#problems + 1] = x
                    end

                    pick.rules = rules
                    if #problems > 0 then
                        refuse(bot, problems, entry.raw)
                        pick.skip = ''
                    end
                end
            end
        end
    end

    -- 2. the party as a whole (one main tank, a White Mage heals, a backup healer has a main healer ...)
    local list = {}
    for _, m in ipairs(members) do
        local mine = nil
        for _, pick in ipairs(picks) do
            if pick.bot:getID() == m:getID() then
                mine = pick
            end
        end

        local job = jobName(m:getMainJob())
        local role = nil
        if mine and mine.p and not mine.skip then
            role = mine.p.role
        elseif m:getID() ~= player:getID() and isBot(m) then
            local e = C.entry(m:getID(), job)
            role = e and e.role or nil
        else
            local r = tonumber(try(function()
                return m:getLocalVar('SQUAD_ROLE')
            end)) or 0
            role = (r == 1 or (r > 16 and r <= 47 and (r - 16) % 2 == 1)) and 'MAIN_TANK' or (job == 'WHM' and 'HEALER' or nil)
        end

        list[#list + 1] = { name = prettyName(m), job = job, bot = m:getID() ~= player:getID() and isBot(m),
                            sub = (m:getSubJob() or 0) ~= 0 and jobName(m:getSubJob()) or nil, role = role }
    end

    local partyProblems = K.partyProblems(list)
    if #partyProblems > 0 and #picks > 0 then
        if (req.round or 0) < c.FIX_ROUNDS then
            fixes = fixes or {}
            for _, pick in ipairs(picks) do
                if not pick.skip then
                    fixes[prettyName(pick.bot)] = { problems = partyProblems, previous = pick.entry.raw or '' }
                end
            end
        else
            say(player, string.format('the bots keep their roles: %s.', partyProblems[1]))
            log('party roles refused: ' .. table.concat(partyProblems, '; '))
        end

        for _, pick in ipairs(picks) do
            pick.skip = pick.skip or ''
        end
    end

    -- 3. write what passed (nothing at all while a fix round is pending for the party)
    local delay = 0
    for _, pick in ipairs(picks) do
        local bot, entry, p = pick.bot, pick.entry, pick.p
        local changed = false
        if pick.skip and pick.skip ~= '' then
            say(player, pick.skip)
        elseif not pick.skip and p then
            local e = pick.e
            local same = e and e.role == p.role and e.num and e.num > 0 and deps.St.valueText(e.params or {}) == deps.St.valueText(p.params)
                and deps.St.valueText(e.extras or {}) == deps.St.valueText(p.extras)
            local notes = C.roleNotes(p.role, p.params, p.extras)
            for _, n in ipairs(p.notes) do
                log(string.format('%s: %s', prettyName(bot), n))
            end

            if same then
                -- nothing to change
            elseif not live then
                say(player, string.format('(dry run) %s would be %s (%d rules)', prettyName(bot), notes, #pick.rules))
                if entry.why and entry.why ~= '' then
                    say(player, '(dry run) why: ' .. entry.why)
                end
            else
                e = C.entry(bot:getID(), pick.job, true, player:getID(), prettyName(bot))
                e.owner, e.bot = player:getID(), prettyName(bot)
                local old = C.currentSet(e)
                local set, why = C.writeSet(e, pick.rules)
                if set == nil then
                    say(player, prettyName(bot) .. ' keeps its rules: ' .. tostring(why))
                    log(prettyName(bot) .. ': not written: ' .. tostring(why))
                else
                    if old then
                        table.insert(e.history, 1, { at = now(), rules = old.rules, why = e.lastWhy or '', role = e.role,
                                                     params = e.params, extras = e.extras })
                        while #e.history > c.HISTORY do
                            table.remove(e.history)
                        end
                    end

                    if e.role ~= p.role or deps.St.valueText(e.params or {}) ~= deps.St.valueText(p.params) then
                        e.paramsAt = now()
                    end

                    e.role, e.params, e.extras, e.level = p.role, p.params, p.extras, bot:getMainLvl()
                    e.lastWhy, e.lastUsed, e.lastNotes = entry.why or '', now(), notes
                    C.use(player, bot, e)
                    C.setPartyRole(player, bot, e)
                    C.saveState()
                    changed = true
                    log(string.format('%s (%s) coach set %d: %s', prettyName(bot), pick.job, set.num, notes))
                    say(player, string.format('%s plays %s (set %d).', prettyName(bot), notes, set.num))
                end
            end
        end

        if not live and entry.say and entry.say ~= '' and not (pick.skip and pick.skip ~= '') then
            say(player, string.format('(dry run) %s would say: %s', prettyName(bot), entry.say))
        end

        if live and entry.say and entry.say ~= '' and (changed or not pick.skip) then
            bot:timer(1500 + delay, function(b)
                chatLine(b, entry.say)
            end)
            delay = delay + 3000
        end
    end

    if answer.note and answer.note ~= '' and not live then
        say(player, '(dry run) ' .. tostring(answer.note))
    end

    return fixes
end

-- the bot uses its coach set now (the set it used before is remembered for !coach off)
function C.use(player, bot, e)
    local P = deps.P
    if not P then
        return
    end

    local cur = P.tempOf and P.tempOf(bot) or nil
    if cur ~= e.num and (e.orig == -1 or e.orig == nil) then
        e.orig = cur or 0
    end

    -- (every time: bots_party.lua keeps a copy of the chosen set, so it takes the new rules too)
    local ok, text = P.setTemp(player, bot, e.num)
    if not ok then
        log(prettyName(bot) .. ': ' .. tostring(text))
    end

    -- the engine builds its rules again (the set's number may be the same, its rules are not)
    bot:setLocalVar('GAMBIT_REBUILD', (bot:getLocalVar('GAMBIT_REBUILD') or 0) + 1)
end

-- ---------------------------------------------------------------- the per-second work for one coached player
function C.tick(player)
    C.poll()
    if C.mode(player) == 0 then
        return
    end

    local c = C.config()
    local ls = L(player)
    local members, bots = C.party(player)
    local t = now()

    -- who is here (joins, job changes); the coach sets of bots here stay fresh
    local here = {}
    for _, b in ipairs(bots) do
        local id, job = b:getID(), jobName(b:getMainJob())
        here[id] = true
        if ls.bots[id] ~= job then
            addEvent(ls, { type = ls.bots[id] and 'jobchange' or 'join', who = prettyName(b),
                           text = string.format('%s %s %s%d', prettyName(b), ls.bots[id] and 'is now a' or 'joined the party as',
                               job, b:getMainLvl()) })
            ls.bots[id] = job
            -- (v2) a bot that already has a role with you takes its coach set and role again at once (after a restart
            -- the game no longer remembers either)
            local back = C.entry(id, job)
            if back and back.role and back.num > 0 and back.owner == player:getID() and C.mode(player) == 2 then
                if back.level ~= b:getMainLvl() and not back.locked then
                    C.rebuild(player, b, back)
                else
                    C.use(player, b, back)
                    C.setPartyRole(player, b, back)
                end
            end
        end

        ls.ents = ls.ents or {}
        ls.ents[id] = b
        local e = C.entry(id, job)
        if e and t - (e.lastUsed or 0) > 300 then
            e.lastUsed = t
            ls.dirty = true
        end
    end

    for id in pairs(ls.bots) do
        if not here[id] then
            ls.bots[id] = nil
            -- (v2) a bot that left plays by its job again (the role it had with you stays saved for next time)
            local gone = ls.ents and ls.ents[id]
            if gone then
                try(function()
                    gone:setLocalVar('SQUAD_ROLE', 0)
                end)
                ls.ents[id] = nil
            end
        end
    end

    if t - cleanedAt >= 3600 then
        local inUse = {}
        for id, job in pairs(ls.bots) do
            inUse[entryKey(id, job)] = true
        end

        local gone = C.cleanup(inUse)
        if gone > 0 then
            log(string.format('cleanup: %d old coach set(s) deleted', gone))
        end
    end

    if ls.dirty and t - (ls.savedAt or 0) > 300 then
        ls.dirty, ls.savedAt = false, t
        C.saveState()
    end

    local zone = try(function()
        return player:getZoneID()
    end)
    if ls.zone ~= zone then
        if ls.zone ~= nil then
            addEvent(ls, { type = 'zone', text = 'the party moved to ' .. tostring(try(function()
                return player:getZoneName()
            end) or 'a new zone') })
        end

        ls.zone = zone
        ls.fights = {}
    end

    local engaged = fightTrack(player, ls, members)

    -- answers that arrived: changes wait for a gap between fights, unless you asked for them
    if ls.answers and #ls.answers > 0 then
        local item = ls.answers[1]
        if not engaged or item.req.ask then
            table.remove(ls.answers, 1)
            local fixes = C.apply(player, ls, members, bots, item)
            if fixes then
                local only, problems, previous = {}, {}, {}
                for name, f in pairs(fixes) do
                    only[name], problems[name], previous[name] = true, f.problems, f.previous
                end

                C.send(player, ls, members, bots, 'fix', { only = only, problems = problems, previous = previous,
                                                           round = (item.req.round or 0) + 1 })
            end
        end
    end

    -- (v2) a bot that levelled up gets its role's rules again (new spells and abilities), no Claude call
    if C.mode(player) == 2 and not engaged then
        for _, b in ipairs(bots) do
            local e = C.entry(b:getID(), jobName(b:getMainJob()))
            if e and e.role and not e.locked and e.owner == player:getID() and e.level ~= b:getMainLvl() then
                C.rebuild(player, b, e)
            end
        end
    end

    if #bots == 0 or ls.pending then
        return
    end

    -- a calm review now and then
    if #ls.events == 0 and t - ls.lastReview >= c.REVIEW_EVERY and ls.fightsSince >= c.REVIEW_MIN_FIGHTS then
        addEvent(ls, { type = 'review', text = string.format('a routine look after %d fights', ls.fightsSince) })
    end

    if #ls.events == 0 then
        return
    end

    -- when to rethink
    local ask, settleUntil = false, 0
    for _, ev in ipairs(ls.events) do
        if ev.type == 'ask' then
            ask = true
        elseif ev.type == 'join' or ev.type == 'jobchange' then
            settleUntil = math.max(settleUntil, ev.t + c.JOIN_SETTLE)
        elseif ev.type == 'zone' then
            settleUntil = math.max(settleUntil, ev.t + c.ZONE_SETTLE)
        end
    end

    while #ls.calls > 0 and t - ls.calls[1] > 3600 do
        table.remove(ls.calls, 1)
    end

    if #ls.calls >= c.CALLS_PER_HOUR then
        if not ls.capSaid then
            ls.capSaid = true
            say(player, string.format('the bots have rethought %d times this hour; they wait a bit now.', #ls.calls))
        end

        return
    end

    ls.capSaid = false
    if not ask then
        if engaged or t < settleUntil or t - ls.lastCall < c.COOLDOWN then
            return
        end
    end

    C.send(player, ls, members, bots, 'coach')
end

-- ---------------------------------------------------------------- party chat
-- strategy words: a line that names a bot (or "bots", "everyone", "guys") and has one of these is for the coach. A plain
-- request ("Gandalf, cure me", "Galadriel sleep that") has none of them and stays a request for bots.lua.
local PLAY_WORDS = { 'stop ', "don't", 'dont ', 'do not', 'never', 'always', 'from now on', 'instead', 'focus', 'save ', 'more ',
                     'less ', 'priorit', 'keep ', 'start ', 'plan', 'rules', 'gambit', 'why did', 'why do', 'why are', 'why is',
                     'back to', 'go back', 'earlier', 'sooner', 'too much', 'too many', 'too often', 'more often', 'less often',
                     'be careful', 'what are you doing', 'whats your', "what's your", 'strategy', 'your role', 'your job is',
                     ' while ', 'whenever', ' when ', ' if you', ' if i', ' if we', ' if someone', ' if anyone', 'between',
                     'out of combat', 'after each', 'after every', 'before each', 'before every', 'every time', 'each time',
                     ' until ', 'at least', ' below ', ' above ', ' under ' }
-- a line that starts with one of these is an order or a request (bots.lua, bots_live_jobtalk.lua), never the coach's
local ORDER_WORDS = { follow = true, stay = true, attack = true, stop = true, release = true, assist = true, come = true,
                      heal = true, rest = true, cure = true, protect = true, shell = true, haste = true, raise = true, refresh = true,
                      regen = true, sneak = true, invis = true, invisible = true, warp = true, buff = true, buffs = true }

-- you said text in party chat. Returns true when it was for the coach (the line is then not chatter for the bots).
function C.onParty(player, text)
    if C.mode(player) == 0 then
        return false
    end

    local ls = L(player)
    local c = C.config()
    ls.chat[#ls.chat + 1] = tostring(text):sub(1, 160)
    while #ls.chat > c.CHAT_KEPT do
        table.remove(ls.chat, 1)
    end

    local low = ' ' .. lower(text) .. ' '
    local _, bots = C.party(player)
    local who = {}
    for _, b in ipairs(bots) do
        local name = lower(prettyName(b))
        if #name >= 3 and low:find('%f[%w]' .. name .. '%f[%W]') then
            who[#who + 1] = prettyName(b)
        end
    end

    if #who == 0 and (low:find('%f[%a]bots%f[%A]') or low:find('%f[%a]everyone%f[%A]') or low:find('%f[%a]guys%f[%A]')
        or low:find('%f[%a]all of you%f[%A]') or low:find('%f[%a]coach%f[%A]')) then
        for _, b in ipairs(bots) do
            who[#who + 1] = prettyName(b)
        end
    end

    if #who == 0 then
        return false
    end


    if xi and xi.squad and type(xi.squad.lineTaken) == 'function' and try(xi.squad.lineTaken, player, text) then
        return false
    end

    -- (2026-12-13) a standing wish ("... to 80%+ hp while out of combat if you have ample mp") is for the coach too: a
    -- percent or a when / while / if clause makes it a rule, not a one-off request
    local policy = low:find('%d+%s*%%') ~= nil or low:find('%%%s*%d+') ~= nil
    for _, w in ipairs({ ' while ', 'whenever', ' when ', ' if ', 'between', 'out of combat', 'from now on', 'every time',
                         'each time', ' until ' }) do
        policy = policy or low:find(w, 1, true) ~= nil
    end

    -- (a line that starts with an order or a spell is a request now, unless it says when: "heal X to 80% between fights")
    local first = low:match('^%s*(%a+)')
    if ORDER_WORDS[first] and not (policy and first ~= 'follow' and first ~= 'stay' and first ~= 'attack' and first ~= 'release') then
        return false
    end

    local play = policy
    for _, w in ipairs(PLAY_WORDS) do
        if play then
            break
        end

        if low:find(w, 1, true) then
            play = true
        end
    end

    if not play then
        return false
    end

    addEvent(ls, { type = 'ask', who = table.concat(who, ', '), text = string.format('%s said to %s: "%s"', prettyName(player),
        table.concat(who, ', '), tostring(text):sub(1, 200)) })
    return true
end

-- ---------------------------------------------------------------- the !coach command
local function botNamed(player, name)
    local _, bots = C.party(player)
    for _, b in ipairs(bots) do
        if lower(prettyName(b)) == lower(name) then
            return b
        end
    end
end

function C.command(player, word, arg, arg2)
    word = lower(word)
    local mode = C.mode(player)
    local function setMode(n)
        player:setCharVar('COACH_MODE', n)
    end

    if word == 'on' or word == 'dry' then
        setMode(1)
        say(player, 'On, dry run: the bots in your party say what they would change, nothing is applied. !coach live applies it.')
    elseif word == 'live' then
        setMode(2)
        say(player, 'Live: the bots in your party change their own coach Rule Sets and tell you in party chat. !coach dry to go back.')
    elseif word == 'off' then
        setMode(0)
        local _, bots = C.party(player)
        local back = 0
        for _, b in ipairs(bots) do
            local e = C.entry(b:getID(), jobName(b:getMainJob()))
            if e and deps.P and deps.P.tempOf(b) == e.num then
                deps.P.setTemp(player, b, (e.orig or 0) > 0 and e.orig or nil)
                b:setLocalVar('GAMBIT_REBUILD', (b:getLocalVar('GAMBIT_REBUILD') or 0) + 1)
                back = back + 1
            end

            C.restoreRole(player, b, e)
        end

        C.saveState()
        say(player, string.format('Off. %d bot(s) went back to the rules and party roles they had before. Their coach sets are kept (!coach clean deletes them).', back))
    elseif word == 'model' then
        for i, m in ipairs(MODELS) do
            if lower(arg) == m then
                player:setCharVar('COACH_MODEL', i)
                say(player, 'The bots think with ' .. m .. ' now.')
                return
            end
        end

        say(player, 'Usage: !coach model sonnet|opus|haiku (now ' .. C.modelOf(player) .. ')')
    elseif word == 'now' then
        if mode == 0 then
            say(player, 'The coach is off (!coach on).')
            return
        end

        addEvent(L(player), { type = 'ask', text = prettyName(player) .. ' asked the bots to look over their plan now' })
        say(player, 'The bots will rethink in a moment.')
    elseif word == 'why' or word == 'undo' or word == 'lock' or word == 'unlock' then
        local bot = arg and botNamed(player, arg)
        if not bot then
            say(player, string.format('Usage: !coach %s <Name> (a bot in your party)', word))
            return
        end

        local job = jobName(bot:getMainJob())
        local e = C.entry(bot:getID(), job, word == 'lock', player:getID(), prettyName(bot))
        if word == 'why' then
            if not e or not e.lastNotes then
                say(player, prettyName(bot) .. ' has not changed its rules yet.')
            else
                say(player, string.format('%s, set %d: %s', prettyName(bot), e.num, e.lastNotes))
                say(player, 'why: ' .. tostring(e.lastWhy))
            end
        elseif word == 'lock' or word == 'unlock' then
            if e then
                e.locked = word == 'lock'
                C.saveState()
            end

            say(player, string.format('%s: rules %s.', prettyName(bot), word == 'lock' and 'locked (the coach leaves them alone, cleanup keeps them)' or 'unlocked'))
        else
            if e and #e.history == 0 and deps.P and deps.P.tempOf(bot) == e.num then
                -- (the first coach version: undo = the rules it had before the coach)
                deps.P.setTemp(player, bot, (e.orig or 0) > 0 and e.orig or nil)
                bot:setLocalVar('GAMBIT_REBUILD', (bot:getLocalVar('GAMBIT_REBUILD') or 0) + 1)
                C.restoreRole(player, bot, e)
                C.saveState()
                say(player, prettyName(bot) .. ' is back on the rules it had before the coach. (!coach lock ' .. prettyName(bot) ..
                    ' keeps the coach away from it.)')
                return
            elseif not e or #e.history == 0 then
                say(player, prettyName(bot) .. ' has no earlier version to go back to.')
                return
            end

            local prev = table.remove(e.history, 1)
            local set, why = C.writeSet(e, prev.rules)
            if set then
                e.lastNotes, e.lastWhy = 'undone: back to the version before', prev.why or ''
                e.role, e.params, e.extras, e.paramsAt = prev.role, prev.params, prev.extras, now()
                C.use(player, bot, e)
                if e.role then
                    C.setPartyRole(player, bot, e)
                end

                C.saveState()
                say(player, string.format('%s is back on its previous coach rules (set %d).', prettyName(bot), set.num))
            else
                table.insert(e.history, 1, prev)
                say(player, 'Undo failed: ' .. tostring(why))
            end
        end
    elseif word == 'role' then
        local words = { tank = 'MAIN_TANK', main = 'MAIN_TANK', maintank = 'MAIN_TANK', offtank = 'OFF_TANK', off = 'OFF_TANK',
                        healer = 'HEALER', heal = 'HEALER', backup = 'BACKUP_HEALER', backuphealer = 'BACKUP_HEALER',
                        nuker = 'NUKER', nuke = 'NUKER', debuffer = 'DEBUFFER', debuff = 'DEBUFFER', melee = 'MELEE', dd = 'MELEE',
                        ranged = 'RANGED', auto = 'auto' }
        local bot = arg and botNamed(player, arg)
        local role = words[string.gsub(lower(arg2), '[^%a]', '')]
        if not bot or not role or not deps.K then
            say(player, 'Usage: !coach role <Name> tank|offtank|healer|backup|nuker|debuffer|melee|ranged|auto')
            return
        end

        local job = jobName(bot:getMainJob())
        local sub = (bot:getSubJob() or 0) ~= 0 and jobName(bot:getSubJob()) or nil
        local e = C.entry(bot:getID(), job, true, player:getID(), prettyName(bot))
        e.owner, e.bot = player:getID(), prettyName(bot)
        if role == 'auto' then
            e.roleByYou = false
            C.saveState()
            say(player, prettyName(bot) .. ': the coach picks its role again.')
            return
        elseif not deps.K.fits(role, job, sub) then
            say(player, string.format('%s (%s) cannot be %s; it can be %s.', prettyName(bot), job, role,
                table.concat(deps.K.rolesFor(job, sub), ', ')))
            return
        end

        if e.role ~= role then
            e.params, e.extras = deps.K.params(role, nil), {}
        end

        e.role, e.roleByYou, e.paramsAt = role, true, now()
        e.level = -1
        if mode == 2 then
            C.rebuild(player, bot, e)
        end

        C.saveState()
        say(player, string.format('%s is your %s now%s; the coach keeps that role and only tunes its numbers. (!coach role %s auto undoes it)',
            prettyName(bot), role, mode == 2 and '' or ' (applied once the coach is live)', prettyName(bot)))
    elseif word == 'clean' then
        local st = C.loadState()
        local keys = {}
        local _, bots = C.party(player)
        for key, e in pairs(st.sets) do
            if e.owner == player:getID() then
                keys[#keys + 1] = key
                for _, b in ipairs(bots) do
                    if b:getID() == e.botId and deps.P.tempOf(b) == e.num then
                        deps.P.setTemp(player, b, (e.orig or 0) > 0 and e.orig or nil)
                        b:setLocalVar('GAMBIT_REBUILD', (b:getLocalVar('GAMBIT_REBUILD') or 0) + 1)
                    end

                    if b:getID() == e.botId then
                        C.restoreRole(player, b, e)
                    end
                end
            end
        end

        local n = C.dropEntries(keys)
        say(player, string.format('Deleted %d coach set(s).', n))
    else
        local st = C.loadState()
        local count = 0
        for _, e in pairs(st.sets) do
            if e.owner == player:getID() then
                count = count + 1
            end
        end

        say(player, string.format('Coach is %s, model %s, %d coach set(s). !coach on|live|dry|off|now|model <m>|why|undo|lock|unlock <Name>|role <Name> <role>|clean',
            mode == 2 and 'live' or (mode == 1 and 'on (dry run)' or 'off'), C.modelOf(player), count))
    end
end

-- for the tests
C._pending = pending
C._reset = function()
    for k in pairs(leaders) do
        leaders[k] = nil
    end

    for k in pairs(pending) do
        pending[k] = nil
    end

    state, cfg, outOffset, polledAt, cleanedAt = nil, nil, nil, 0, 0
end

return C
