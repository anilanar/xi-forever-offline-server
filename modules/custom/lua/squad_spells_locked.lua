-----------------------------------
-- !squad spells locked (2026-11-30, Cove: "!squad spells could list current spells that are locked that your squad
-- could learn"). With the launcher option "learn spells from scrolls" on, a spell a job learns at level 18 or above
-- needs its scroll given to the squad once (squad.lua squadLearnScroll). This lists, for the jobs your mates are on
-- now (main and support job), the spells they are high enough to cast but still need the scroll for, and how many
-- more come at higher levels. Blue magic is left out: it is learned from monsters, not scrolls.
--
-- Called from squad.lua (near Lua's local limit, so the work is here):
--   require('modules/custom/lua/squad_spells_locked')(player, squad, unlocks, ctx)
--   squad   = GetSquad(charId); unlocks = GetSquadUnlocks(charId)
--   ctx     = { say, pretty (spell name), jobNames, levelsFor (xi.squad.levelsFor), spellKey (SQUAD_SPELL_KEY) }
-----------------------------------
local BLU          = 16
local SCROLL_BASE  = 4608 -- a spell's scroll is item 4608 + spell id (squad.cpp squadScrollSpell)
local AUTO_BELOW   = 18
local LINE_CHARS   = 118 -- (2026-12-02, Hasuko: names cut off) a chat line is cut after about 150 characters
local MAX_LEVEL    = 75  -- the era's level cap: spells above it are never counted

local hasScroll = {} -- [spell id] = true / false (cached: SquadScrollSpell looks at the item)

local function scrollTeaches(spellId)
    if hasScroll[spellId] == nil then
        local ok, sc = pcall(SquadScrollSpell, SCROLL_BASE + spellId)
        hasScroll[spellId] = ok and type(sc) == 'table' and sc.spell == spellId
    end

    return hasScroll[spellId]
end

-- (2026-12-02, Hasuko: "also some OOE spells") the expansion each spell belongs to, from the server's own spell list
-- (sql/spell_list.sql content_tag); a spell of an expansion this world has off is never listed. nil: could not be read.
local contentOf = nil
local function spellContent()
    if contentOf ~= nil then
        return contentOf or nil
    end

    contentOf = false
    local f = io.open('sql/spell_list.sql', 'r')
    if not f then
        -- (2026-12-10) LandSandBoat moved the spell list to data/spells.yaml: each spell's "id:" and "content:" lines
        local y = io.open('data/spells.yaml', 'r')
        if not y then
            return nil
        end

        local map, id = {}, nil
        for line in y:lines() do
            if line:match('^  %S') then
                id = nil
            end

            local n = line:match('^    id:%s+(%d+)')
            if n then
                id = tonumber(n)
            end

            local tag = line:match('^    content:%s+(%w+)')
            if tag and id then
                map[id] = string.lower(tag)
            end
        end

        y:close()
        contentOf = map
        return map
    end

    local map = {}
    for line in f:lines() do
        local id = line:match('^INSERT INTO `spell_list` VALUES %((%d+),')
        if id then
            local tag = line:match(',([^,]+),[^,]+,[^,]+%);%s*$')
            tag = tag and tag:match("^'(%w+)'$")
            if tag then
                map[tonumber(id)] = string.lower(tag)
            end
        end
    end

    f:close()
    contentOf = map
    return map
end

local function inEra(spellId)
    local map = spellContent()
    local tag = map and map[spellId]
    if not tag then
        return true
    end

    if type(squadContentOn) == 'function' then
        local ok, on = pcall(squadContentOn, tag)
        return not ok or on == true
    end

    return true
end

-- the names in lines that fit the chat: the first with the job, the rest indented
local function wrap(head, names)
    local lines, cur = {}, head
    for i, name in ipairs(names) do
        local piece = (i == #names) and name or (name .. ',')
        if #cur + 1 + #piece > LINE_CHARS and cur ~= head and cur ~= '   ' then
            lines[#lines + 1] = cur
            cur = '   ' .. piece
        else
            cur = (cur == head or cur == '   ') and (cur .. piece) or (cur .. ' ' .. piece)
        end
    end

    lines[#lines + 1] = cur
    return lines
end

-- [job id] = the highest level a mate has it at right now (main or support job)
local function jobsInSquad(player, squad, levelsFor)
    local jobs = {}
    for _, mate in ipairs(squad or {}) do
        local ok, main, sub, subLevel = pcall(levelsFor, mate, nil, player)
        if ok then
            if mate.mjob and mate.mjob > 0 and (jobs[mate.mjob] or 0) < main then
                jobs[mate.mjob] = main
            end

            if sub and sub > 0 and (jobs[sub] or 0) < subLevel then
                jobs[sub] = subLevel
            end
        end
    end

    return jobs
end

-- the spells `jobs` ([job id] = level) could cast now but still need the scroll for: now[job] = { { at, name, key } },
-- and how many more of those jobs' spells come at higher levels (up to the cap)
local function scan(D, jobs, unlocks, spellKey, pretty)
    local now, later = {}, 0
    for name, s in pairs(D.SPELL) do
        local id = s.id
        if id and id > 0 and id < 1024 and type(s.lv) == 'table' and not unlocks[spellKey + id] then
            local anyNow, anyLater = false, false
            for job, level in pairs(jobs) do
                local at = s.lv[job]
                if job ~= BLU and at and at >= AUTO_BELOW and at <= MAX_LEVEL and inEra(id) and scrollTeaches(id) then
                    if at <= level then
                        now[job] = now[job] or {}
                        table.insert(now[job], { at = at, name = pretty(string.lower(name)), key = string.lower(name) })
                        anyNow = true
                    else
                        anyLater = true
                    end
                end
            end

            if anyLater and not anyNow then
                later = later + 1
            end
        end
    end

    return now, later
end

local function locked(player, squad, unlocks, ctx)
    local okData, D = pcall(require, 'modules/custom/lua/core_spell_data')
    if not okData or type(D) ~= 'table' or type(D.SPELL) ~= 'table' then
        ctx.say(player, 'The spell list could not be read, so the locked spells cannot be shown.')
        return
    end

    if type(SquadScrollSpell) ~= 'function' then
        ctx.say(player, 'This server is too old to list locked spells.')
        return
    end

    local jobs = jobsInSquad(player, squad, ctx.levelsFor)
    if next(jobs) == nil then
        ctx.say(player, 'You have no squad mates yet.')
        return
    end

    local now, later = scan(D, jobs, unlocks, ctx.spellKey, ctx.pretty)

    local order = {}
    for job in pairs(now) do
        order[#order + 1] = job
    end

    table.sort(order)
    if #order == 0 then
        ctx.say(player, 'Nothing is locked at your mates\' current jobs and levels: every spell they can cast now is learned.')
    else
        ctx.say(player, 'Spells your mates could cast now but still need the scroll for (trade it to a mate, or !squad give scroll_of_<spell>):')
        for _, job in ipairs(order) do
            local list = now[job]
            table.sort(list, function(a, b)
                if a.at ~= b.at then
                    return a.at < b.at
                end

                return a.name < b.name
            end)

            local names = {}
            for _, entry in ipairs(list) do
                names[#names + 1] = entry.name
            end

            for _, line in ipairs(wrap((ctx.jobNames[job] or ('job ' .. job)) .. ' (lv ' .. jobs[job] .. '): ', names)) do
                ctx.say(player, line)
            end
        end
    end

    if later > 0 then
        ctx.say(player, string.format('%d more of their jobs\' spells come at higher levels, up to %d (they need scrolls too).', later, MAX_LEVEL))
    end
end

-- (2026-12-01, Hasuko: "it says she learnt them and she doesn't know them") the level-up line ("<mate> learns: ...")
-- named every spell of the new level. With spells from scrolls on, the ones the job gets at 18 or above come only from
-- a scroll: they are named only when the squad already learned that scroll. Anything that goes wrong: the list as it was.
local function levelUpShown(mate, names, scrollsOn, unlocks, spellKey)
    if not scrollsOn or type(names) ~= 'table' or #names == 0 then
        return names
    end

    local ok, result = pcall(function()
        local D = require('modules/custom/lua/core_spell_data')
        local job = mate:getMainJob()
        local out = {}
        for _, name in ipairs(names) do
            local s = D.SPELL[string.upper(tostring(name))]
            local at = s and type(s.lv) == 'table' and s.lv[job]
            if not (at and at >= AUTO_BELOW and at < 255) or (s.id and unlocks[(spellKey or 60000) + s.id]) then
                out[#out + 1] = name
            end
        end

        return out
    end)

    return ok and type(result) == 'table' and result or names
end

-- (2026-12-02, Hasuko: "Can we get a GUI version") the Squads menu's Spells and abilities window shows one mate's
-- locked spells: !squad sheet adds, after the mate's spells,
--   squadsheet:lockedspell|<spell, lower case with _>|<level>|<job>   squadsheet:lockedlater|<how many at higher levels>
-- for its main and support job at their levels now. ctx = { say, jobNames, spellKey }. Nothing when scrolls are off.
local function sheet(player, mate, main, sub, subLevel, unlocks, ctx)
    local okData, D = pcall(require, 'modules/custom/lua/core_spell_data')
    if not okData or type(D) ~= 'table' or type(D.SPELL) ~= 'table' or type(SquadScrollSpell) ~= 'function' then
        return
    end

    local jobs = {}
    if mate.mjob and mate.mjob > 0 then
        jobs[mate.mjob] = main or 0
    end

    if sub and sub > 0 and (jobs[sub] or 0) < (subLevel or 0) then
        jobs[sub] = subLevel
    end

    local now, later = scan(D, jobs, unlocks or {}, ctx.spellKey or 60000, function(n) return n end)
    local rows = {}
    for job, list in pairs(now) do
        for _, entry in ipairs(list) do
            rows[#rows + 1] = { at = entry.at, key = entry.key, job = (ctx.jobNames or {})[job] or tostring(job) }
        end
    end

    table.sort(rows, function(a, b)
        if a.at ~= b.at then
            return a.at < b.at
        end

        return a.key < b.key
    end)
    for _, row in ipairs(rows) do
        ctx.say(player, string.format('squadsheet:lockedspell|%s|%d|%s', row.key, row.at, row.job))
    end

    ctx.say(player, string.format('squadsheet:lockedlater|%d', later))
end

-- require('modules/custom/lua/squad_spells_locked')(player, squad, unlocks, ctx) lists the locked spells;
-- .levelUpShown(mate, names, scrollsOn, unlocks, spellKey) filters the level-up line
return setmetatable({ levelUpShown = levelUpShown, sheet = sheet }, {
    __call = function(_, ...)
        return locked(...)
    end,
})
