-----------------------------------
-- Bot A/B experiments (2026-12-14, for Anil: "should we build an a/b test system so that we can run experiments")
--
-- World-bot parties are split into two groups, A and B, by their leader (a fixed coin flip per leader and experiment
-- name), and a behaviour switch in bots_hunt_config.lua can be on for one group only. Both groups then hunt at the same
-- time, in the same zones, day and night, so the report compares like with like instead of before-and-after.
--
--   EXPERIMENT = 'bindrun'   the experiment's name (also the coin: a new name deals new groups); '' or nil = none
--   BIND_RUN   = 'A'         a switch: true = on for all, false = off for all, 'A' / 'B' = on for that group only
--
-- Switches known here (and their value when the config leaves them out): BIND_RUN (true), AGGRO_WATCH (true), NM_CAMP
-- (true). With no
-- EXPERIMENT a switch set to 'A' or 'B' counts as on. A solo bot is its own leader; bots in a real player's party are
-- in no group (switches at their plain default).
--
-- Log lines (no percent sign in any of them: the map log formatter throws on it):
--   pulls ... (..., party of 6, group A)                      on every bot party pull
--   [bots] party at the death of X: ... || group A             on every bot party death snapshot
--   [bots] experiment NAME: group A (BIND_RUN on) exp N, shares N, bot-s N, parties N | group B (...) ... | in N s
--       every 5 minutes: exp the bots in bot parties earned (the server's own exp per kill, before any rate setting),
--       the seconds bots spent in bot parties, and how many parties each group has now
-- backups\bots\report\rep_json.py turns these into ab.json for the "Bot performance reports" dashboard.
-- Used by bots_hunt.lua (H.AB) and late/zz_bots_ab.lua (the exp hook).
-----------------------------------
local AB = { sw = {}, exp = {}, secs = {}, kills = {} }

-- (2026-12-14) NM_CAMP: bots camp lottery NMs now and then (bots_nm.lua); a solo bot is its own leader, so 'A' gives the
-- camps to group A's solo bots and party leaders only
local SWITCHES = { BIND_RUN = true, AGGRO_WATCH = true, NM_CAMP = true }
local GROUPS = { 'A', 'B' }

local function hash(s)
    local h = 5381
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 2147483647
    end

    return h
end

local function isBotId(id)
    return type(BotIsBot) == 'function' and BotIsBot(id) == true
end

local function reset()
    AB.exp, AB.secs, AB.kills = { A = 0, B = 0 }, { A = 0, B = 0 }, { A = 0, B = 0 }
    AB.since, AB.lastAt = os.time(), nil
end

reset()

-- from bots_hunt.lua's H.applyTuning, each time it reads bots_hunt_config.lua (every 10 s)
function AB.configure(c)
    c = type(c) == 'table' and c or {}
    local name = type(c.EXPERIMENT) == 'string' and c.EXPERIMENT:match('^%s*(.-)%s*$') or ''
    name = name ~= '' and name or nil
    if name ~= AB.name then
        AB.name = name
        reset()
    end

    for k, def in pairs(SWITCHES) do
        local v = c[k]
        if type(v) == 'string' then
            v = v:upper()
        end

        if v == 'A' or v == 'B' or v == true or v == false then
            AB.sw[k] = v
        else
            AB.sw[k] = def
        end
    end

    local sig = 'experiment: ' .. (AB.name and (AB.name .. ', ' .. AB.describe()) or 'none')
    if sig ~= AB.sig then
        print('[bots] ' .. sig)
        AB.sig = sig
    end
end

-- 'BIND_RUN on in group A only, AGGRO_WATCH on'
function AB.describe(group)
    local keys = {}
    for k in pairs(SWITCHES) do
        keys[#keys + 1] = k
    end

    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do
        local v = AB.sw[k]
        if v == nil then
            v = SWITCHES[k]
        end

        if group then
            if v == 'A' or v == 'B' then
                out[#out + 1] = k .. (v == group and ' on' or ' off')
            end
        elseif v == 'A' or v == 'B' then
            out[#out + 1] = k .. ' on in group ' .. v .. ' only'
        else
            out[#out + 1] = k .. (v and ' on' or ' off')
        end
    end

    return #out > 0 and table.concat(out, ', ') or 'no switch'
end

-- 'A' / 'B' for a bot (its party leader's group; a solo bot its own), nil with no experiment or a real player leading
function AB.groupOf(bot)
    if not AB.name or not bot then
        return nil
    end

    local ok, g = pcall(function()
        local lead = bot:getPartyLeader() or bot
        if not isBotId(lead:getID()) then
            return nil
        end

        return hash(AB.name .. ':' .. tostring(lead:getID())) % 2 == 0 and 'A' or 'B'
    end)

    return ok and g or nil
end

-- is switch `name` on for this bot?
function AB.on(name, bot)
    local v = AB.sw[name]
    if v == nil then
        v = SWITCHES[name]
    end

    if v == 'A' or v == 'B' then
        if not AB.name then
            return true
        end

        local g = AB.groupOf(bot)
        if g == nil then
            return SWITCHES[name] ~= false
        end

        return g == v
    end

    return v ~= false
end

-- ', group A' (or '') for the end of a log line
function AB.tag(bot)
    local g = AB.groupOf(bot)
    return g and (', group ' .. g) or ''
end

-- a bot of an all-bot party of 2 or more: its group, else nil
local function partyGroup(bot)
    if bot:getPartySize() < 2 then
        return nil
    end

    for _, m in pairs(bot:getParty() or {}) do
        if m:getObjType() == xi.objType.PC and not isBotId(m:getID()) then
            return nil
        end
    end

    return AB.groupOf(bot)
end

-- from late/zz_bots_ab.lua: the exp xi.experiencePoints.calculate gave a party member for a kill
function AB.gained(member, result)
    if not AB.name or type(result) ~= 'table' or not member or not isBotId(member:getID()) then
        return
    end

    local exp = tonumber(result.exp) or 0
    local g = exp > 0 and partyGroup(member)
    if g then
        AB.exp[g] = AB.exp[g] + exp
        AB.kills[g] = AB.kills[g] + 1
    end
end

-- from H.tick: bot-seconds in bot parties every 30 s, the 5-minute line
function AB.tick(ids)
    if not AB.name then
        return
    end

    local t = os.time()
    if t < (AB.nextAt or 0) then
        return
    end

    local dt = AB.lastAt and math.min(t - AB.lastAt, 120) or 0
    AB.lastAt, AB.nextAt = t, t + 30
    local parties = { A = {}, B = {} }
    local nparties = { A = 0, B = 0 }
    for _, id in ipairs(ids or {}) do
        local bot = GetPlayerByID(id)
        local okG, g = pcall(function()
            return bot and partyGroup(bot) or nil
        end)
        if okG and g then
            AB.secs[g] = AB.secs[g] + dt
            local lead = bot:getPartyLeader()
            local lid = lead and lead:getID() or id
            if not parties[g][lid] then
                parties[g][lid] = true
                nparties[g] = nparties[g] + 1
            end
        end
    end

    if t - AB.since < 300 then
        return
    end

    local parts = {}
    for _, g in ipairs(GROUPS) do
        parts[#parts + 1] = string.format('group %s (%s) exp %d, shares %d, bot-s %d, parties %d', g, AB.describe(g), AB.exp[g],
            AB.kills[g], AB.secs[g], nparties[g])
    end

    print(string.format('[bots] experiment %s: %s | in %d s', AB.name, table.concat(parts, ' | '), t - AB.since))
    local last = AB.lastAt
    reset()
    AB.lastAt = last
end

return AB
