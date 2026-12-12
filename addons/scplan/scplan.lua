--[[
* scplan - plan skillchains before a fight (XI: Forever Offline, Ashita v4).
*
* Lists the 2-step and 3-step skillchains your party can make: who opens and who closes,
* with which weapon skill, what each step forms and which elements can burst on it.
* It plans ahead only; it never tracks skillchains that are open on a mob.
*
* Usage:
*   /scplan            open or close the planner window (it refreshes the party when it opens)
*   /scplan refresh    ask the server again for the party's weapon skills
*   /scplan print      write the best 2-step and 3-step options to the chat log
*
* Where the weapon skills come from:
*   - You: the weapon skill list the server gave your client (your real weapon and skill).
*   - Squad mates that are out, and bots with their gambit engine on: the server's own list for
*     what they hold now (the same "!gsq wsl" request the Gambits editor uses).
*   - Anyone else: an estimate from job, level and a weapon type you pick in the window, with the
*     skill at the cap for that level. Estimates are marked "est." in the window.
*   - In the window you can also swap any member to another weapon type ("what if Gimli used a
*     Great Axe?"). That is an estimate too.
*
* Weapon skill properties, the skillchain table, skill ranks and caps are generated from the
* server's own data (scplan_data.lua). The order rule is the server's: every property the
* target resonates with is tried, in order, against every property of the next weapon skill,
* and the first pair in the table wins. A 3rd step only sees the skillchain the 2nd step made.
--]]

addon.name    = 'scplan';
addon.author  = 'Claude for Anil';
addon.version = '1.1';
addon.desc    = 'Plan 2-step and 3-step skillchains for your party before a fight.';
addon.link    = '';

require 'common';

local chat  = require 'chat';
local imgui = require 'imgui';
local D;
do
    local ok, mod = pcall(require, 'scplan_data');
    if not ok or type(mod) ~= 'table' then
        mod = dofile(string.format('%s\\scplan_data.lua', addon.path or ''));
    end
    D = mod;
end

-----------------------------------------------------------------------------------------------
-- Skillchain names, tiers and burst elements (from battleutils.cpp GetSkillchainTier and
-- GetSkillchainMagicElement)
-----------------------------------------------------------------------------------------------
local SC = {
    [1]  = { name = 'Transfixion',   tier = 1, el = { 'Light' } },
    [2]  = { name = 'Compression',   tier = 1, el = { 'Dark' } },
    [3]  = { name = 'Liquefaction',  tier = 1, el = { 'Fire' } },
    [4]  = { name = 'Scission',      tier = 1, el = { 'Earth' } },
    [5]  = { name = 'Reverberation', tier = 1, el = { 'Water' } },
    [6]  = { name = 'Detonation',    tier = 1, el = { 'Wind' } },
    [7]  = { name = 'Induration',    tier = 1, el = { 'Ice' } },
    [8]  = { name = 'Impaction',     tier = 1, el = { 'Thunder' } },
    [9]  = { name = 'Gravitation',   tier = 2, el = { 'Dark', 'Earth' } },
    [10] = { name = 'Distortion',    tier = 2, el = { 'Water', 'Ice' } },
    [11] = { name = 'Fusion',        tier = 2, el = { 'Light', 'Fire' } },
    [12] = { name = 'Fragmentation', tier = 2, el = { 'Wind', 'Thunder' } },
    [13] = { name = 'Light',         tier = 3, el = { 'Light', 'Fire', 'Wind', 'Thunder' } },
    [14] = { name = 'Darkness',      tier = 3, el = { 'Dark', 'Earth', 'Water', 'Ice' } },
    [15] = { name = 'Light II',      tier = 4, el = { 'Light', 'Fire', 'Wind', 'Thunder' } },
    [16] = { name = 'Darkness II',   tier = 4, el = { 'Dark', 'Earth', 'Water', 'Ice' } },
};

-- the spell family that bursts on an element (BLM/RDM nukes; Banish for light)
local NUKE = { Fire = 'Fire', Ice = 'Blizzard', Wind = 'Aero', Earth = 'Stone', Thunder = 'Thunder', Water = 'Water', Light = 'Banish' };

local TIER_COLOR = {
    [1] = { 0.75, 0.85, 1.00, 1.0 },
    [2] = { 0.55, 1.00, 0.55, 1.0 },
    [3] = { 1.00, 0.85, 0.35, 1.0 },
    [4] = { 1.00, 0.55, 0.30, 1.0 },
};

local WEAPON_LABEL = {
    hand_to_hand = 'Hand-to-Hand', dagger = 'Dagger', sword = 'Sword', great_sword = 'Great Sword', axe = 'Axe',
    great_axe = 'Great Axe', scythe = 'Scythe', polearm = 'Polearm', katana = 'Katana', great_katana = 'Great Katana',
    club = 'Club', staff = 'Staff', archery = 'Archery', marksmanship = 'Marksmanship', throwing = 'Throwing',
};
local WEAPON_ORDER = { 'hand_to_hand', 'dagger', 'sword', 'great_sword', 'axe', 'great_axe', 'scythe', 'polearm', 'katana',
                       'great_katana', 'club', 'staff', 'archery', 'marksmanship', 'throwing' };
local RANK_ORDER = { a_plus = 1, a = 2, b_plus = 3, b = 4, b_minus = 5, c_plus = 6, c = 7, c_minus = 8, d = 9, e = 10, f = 11, g = 12 };

-- the server's FormSkillchain: resonance properties in order, against the skill's properties in order; first match wins
local function form(resonance, skill)
    for _, r in ipairs(resonance) do
        local row = D.CHAIN[r];
        if row then
            for _, s in ipairs(skill) do
                if row[s] then
                    return row[s];
                end
            end
        end
    end
    return nil;
end

local function job_name(id)
    return D.JOBS[id or 0] or '-';
end

local function skill_cap(job, level, weapon)
    local ranks = D.RANKS[weapon];
    local rank = ranks and ranks[job];
    if rank == nil or level == nil or level < 1 then
        return 0;
    end
    local lv = math.min(level, 99);
    while lv > 0 and D.CAPS[lv] == nil do
        lv = lv - 1;
    end
    return (D.CAPS[lv] and D.CAPS[lv][rank]) or 0;
end

-- weapon types this member's jobs can skill up, best rank first
local function weapon_choices(m)
    local out = {};
    for _, w in ipairs(WEAPON_ORDER) do
        local ranks = D.RANKS[w];
        local best = nil;
        for _, j in ipairs({ m.job, m.sjob }) do
            local r = ranks and ranks[j];
            if r and (best == nil or RANK_ORDER[r] < best) then
                best = RANK_ORDER[r];
            end
        end
        if best then
            out[#out + 1] = { w = w, rank = best };
        end
    end
    table.sort(out, function (a, b)
        if a.rank ~= b.rank then return a.rank < b.rank; end
        return a.w < b.w;
    end);
    local list = {};
    for _, e in ipairs(out) do list[#list + 1] = e.w; end
    return list;
end

-- the weapon skills a job and level reach with a weapon type, skill at the cap (no quest weapon skills)
local function estimate_ws(m, weapon)
    local cap = math.max(skill_cap(m.job, m.level, weapon), skill_cap(m.sjob, m.slevel, weapon));
    local ids = {};
    for id, ws in pairs(D.WS) do
        if ws.skill == weapon and not ws.unlock and ws.level > 0 and ws.level <= cap
            and (ws.jobs[m.job] or (not ws.main and m.sjob and ws.jobs[m.sjob])) then
            ids[#ids + 1] = id;
        end
    end
    table.sort(ids, function (a, b) return D.WS[a].level < D.WS[b].level; end);
    return ids, cap;
end

-----------------------------------------------------------------------------------------------
-- State
-----------------------------------------------------------------------------------------------
local S = {
    open      = { false },
    members   = {},     -- see refresh_party()
    server    = {},     -- lower name -> mate line from !gsq mates
    serverWs  = {},     -- lower name -> { ids } from !gsq wsl
    serverErr = {},     -- lower name -> text
    status    = 'Not refreshed yet.',
    busy      = false,
    plan      = nil,
    show2     = { true },
    show3     = { true },
    minTier   = 1,
    must      = 0,      -- 0 = anyone, else member index that has to take part
    nextId    = 900000 + (os.time() % 90000),
};

-----------------------------------------------------------------------------------------------
-- Talking to the server: "/say !gsq ..." lines, one at a time, answers "GSQ|id|kind|..."
-----------------------------------------------------------------------------------------------
local Q = { queue = {}, cur = nil, lastSend = -10, owned = {}, rejectAt = -10, zoning = false, settleUntil = 0 };
local GAP, TIMEOUT = 1.1, 4.0;

local function now()
    if ashita and ashita.time and type(ashita.time.get_tick64) == 'function' then
        local ok, n = pcall(ashita.time.get_tick64);
        if ok and type(n) == 'number' then
            return n / 1000;
        end
    end
    return os.clock();
end

local function plain(message)
    local t = tostring(message or ''):gsub('%z', ''):gsub('[\30\31].', ''):gsub('\127.', '');
    return (t:gsub('^%s+', ''):gsub('%s+$', ''));
end

local function split(text, sep)
    local out, start = {}, 1;
    while true do
        local at = string.find(text, sep, start, true);
        if not at then
            out[#out + 1] = string.sub(text, start);
            return out;
        end
        out[#out + 1] = string.sub(text, start, at - 1);
        start = at + #sep;
    end
end

local function request(words, on_line, on_fail)
    S.nextId = S.nextId + 1;
    local id = tostring(S.nextId);
    local line = string.format('/say !gsq %s %s', words[1], id);
    for i = 2, #words do
        line = line .. ' ' .. words[i];
    end
    Q.owned[id] = true;
    Q.queue[#Q.queue + 1] = { id = id, line = line, on_line = on_line, on_fail = on_fail, tries = 0 };
end

local function finish_current()
    Q.cur = nil;
end

local function pump()
    local t = now();
    local cur = Q.cur;
    if cur then
        if t - cur.sentAt > TIMEOUT then
            if cur.tries < 3 then
                table.insert(Q.queue, 1, cur); -- send it again (every request here only reads)
            elseif cur.on_fail then
                cur.on_fail('no answer from the server');
            end
            Q.cur = nil;
        end
        return;
    end
    if #Q.queue == 0 or Q.zoning or t < Q.settleUntil or t - Q.lastSend < GAP then
        return;
    end
    local c = AshitaCore:GetChatManager();
    local ok, open = pcall(function () return c:IsInputOpen(); end);
    if ok and (open == true or (type(open) == 'number' and open ~= 0)) then
        return; -- never while you are typing
    end
    cur = table.remove(Q.queue, 1);
    cur.tries = cur.tries + 1;
    cur.sentAt = t;
    Q.cur = cur;
    Q.lastSend = t;
    c:QueueCommand(1, cur.line);
end

-- returns true when the line is ours and should be hidden
local function on_text(message)
    local text = plain(message):gsub('^%[%d%d?:%d%d:%d%d%]%s*', '');
    local at = string.find(text, 'GSQ|', 1, true);
    if at then
        local f = split(string.sub(text, at), '|');
        if Q.owned[f[2]] then
            local cur = Q.cur;
            if cur and cur.id == f[2] then
                cur.sentAt = now(); -- an answer resets the timeout
                local verdict = cur.on_line(f);
                if verdict == 'done' then
                    finish_current();
                end
            end
            return true;
        end
        return false;
    end
    -- the client refused our line (it never reached the server): send it again
    if string.sub(text, 1, 3) == '>> ' then
        local id = string.match(text, '!gsq %S+ (%d+)');
        if id and Q.owned[id] then
            Q.rejectAt = now();
            if Q.cur and Q.cur.id == id then
                Q.cur.sentAt = now() - TIMEOUT - 1;
            end
            return true;
        end
        return false;
    end
    if now() - Q.rejectAt < 1.0 and string.match(text, '^%.%.%.%s*A command error occurred%.$') then
        return true;
    end
    -- the client's echo of our own /say
    local id = string.match(text, '^%S+ : !gsq %S+ (%d+)');
    if id and Q.owned[id] then
        return true;
    end
    return false;
end

-----------------------------------------------------------------------------------------------
-- The party
-----------------------------------------------------------------------------------------------
local compute_plan;

local function my_weapon_skills()
    local player = AshitaCore:GetMemoryManager():GetPlayer();
    local ids = {};
    for id, _ in pairs(D.WS) do
        local ok, has = pcall(function () return player:HasWeaponSkill(id); end);
        if ok and has then
            ids[#ids + 1] = id;
        end
    end
    table.sort(ids, function (a, b) return D.WS[a].level < D.WS[b].level; end);
    return ids;
end

-- fills S.members from the client's party, and the server's answers where there are any
local function refresh_party()
    local party = AshitaCore:GetMemoryManager():GetParty();
    local old = {};
    for _, m in ipairs(S.members) do
        old[m.key] = m;
    end
    local list = {};
    for i = 0, 5 do
        if party:GetMemberIsActive(i) == 1 then
            local name = party:GetMemberName(i);
            if name and name ~= '' then
                local key = name:lower();
                local sv = S.server[key];
                local m = {
                    key    = key,
                    name   = name,
                    me     = (i == 0),
                    job    = job_name(party:GetMemberMainJob(i)),
                    level  = party:GetMemberMainJobLevel(i),
                    sjob   = party:GetMemberSubJob(i) ~= 0 and job_name(party:GetMemberSubJob(i)) or nil,
                    slevel = party:GetMemberSubJobLevel(i),
                    kind   = (i == 0) and 'me' or 'other',
                    use    = { true },
                };
                if sv and not m.me then
                    m.kind, m.job, m.level = sv.kind, sv.job, sv.level;
                    m.sjob, m.slevel = sv.sjob, sv.slevel;
                end
                local prev = old[key];
                if prev then
                    m.use, m.weapon = prev.use, prev.weapon; -- keep your choices across refreshes
                end
                list[#list + 1] = m;
            end
        end
    end
    S.members = list;
end

-- the weapon skills a member is planned with: { ids }, source text, estimated?
local function member_ws(m)
    if m.weapon == nil then
        if m.me then
            return my_weapon_skills(), 'your list', false;
        end
        local ws = S.serverWs[m.key];
        if ws then
            return ws, 'server', false;
        end
    end
    local weapon = m.weapon or weapon_choices(m)[1]; -- no list from anywhere: the job's best weapon type
    if weapon == nil then
        return {}, 'unknown job', true;
    end
    m.shownWeapon = weapon;
    local ids, cap = estimate_ws(m, weapon);
    return ids, string.format('%s at skill %d (the cap for the level)', WEAPON_LABEL[weapon] or weapon, cap), true;
end

local function refresh()
    S.server, S.serverWs, S.serverErr = {}, {}, {};
    S.busy = true;
    S.status = 'Asking the server for the squad...';
    refresh_party();
    compute_plan();
    local pending = 0;
    local function maybe_done()
        if pending == 0 then
            S.busy = false;
            refresh_party();
            compute_plan();
            S.status = 'Up to date.';
        end
    end
    request({ 'mates', 'm1' }, function (f)
        if f[3] == 'mate' then
            -- GSQ|id|mate|slot|mateId|name|JOB|level|SUB|chosen|out|sublevel|...|kind|presence
            local name = f[6] or '';
            S.server[name:lower()] = {
                slot = f[4], name = name, job = f[7], level = tonumber(f[8]) or 0,
                sjob = (f[9] ~= '-' and f[9] ~= '') and f[9] or nil, slevel = tonumber(f[12]) or 0,
                out = f[11] == '1', kind = f[18] or 'mate', presence = f[19] or (f[11] == '1' and 'out' or 'off'),
            };
            return nil;
        elseif f[3] == 'end' or f[3] == 'err' then
            if f[3] == 'err' then
                S.status = 'Server: ' .. tostring(f[5] or f[4]);
            end
            refresh_party();
            for _, m in ipairs(S.members) do
                local sv = S.server[m.key];
                if sv and not m.me and (sv.out or sv.presence == 'out') then
                    pending = pending + 1;
                    local ids = {};
                    request({ 'wsl', sv.slot }, function (g)
                        if g[3] == 'wsl' then
                            for entry in string.gmatch(g[4] or '', '[^,]+') do
                                local wid = tonumber(string.match(entry, '^(%d+):'));
                                if wid and D.WS[wid] then
                                    ids[#ids + 1] = wid;
                                end
                            end
                            return nil;
                        end
                        if g[3] == 'end' then
                            S.serverWs[m.key] = ids;
                        else
                            S.serverErr[m.key] = g[5] or g[4] or 'error';
                        end
                        pending = pending - 1;
                        maybe_done();
                        return 'done';
                    end, function (why)
                        S.serverErr[m.key] = why;
                        pending = pending - 1;
                        maybe_done();
                    end);
                end
            end
            maybe_done();
            return 'done';
        end
        return nil;
    end, function (why)
        S.status = 'The server did not answer (' .. why .. '). Showing estimates.';
        S.busy = false;
        refresh_party();
        compute_plan();
    end);
end

-----------------------------------------------------------------------------------------------
-- The plan
-----------------------------------------------------------------------------------------------
compute_plan = function ()
    local mem = {};
    for _, m in ipairs(S.members) do
        local ids, source, est = member_ws(m);
        m.ws, m.source, m.est = ids, source, est;
        if m.use[1] and #ids > 0 then
            mem[#mem + 1] = m;
        end
    end

    local results = {}; -- sc id -> { steps = 2|3 -> { route key -> { members, combos = { text } } } }
    local function add(sc, steps, ms, text)
        local r = results[sc];
        if r == nil then
            r = { [2] = {}, [3] = {}, n2 = 0, n3 = 0 };
            results[sc] = r;
        end
        local names = {};
        for _, x in ipairs(ms) do names[#names + 1] = x.name; end
        local key = table.concat(names, ' > ');
        local route = r[steps][key];
        if route == nil then
            route = { key = key, members = ms, combos = {} };
            r[steps][key] = route;
        end
        route.combos[#route.combos + 1] = text;
        if steps == 2 then r.n2 = r.n2 + 1; else r.n3 = r.n3 + 1; end
    end

    for _, a in ipairs(mem) do
        for _, b in ipairs(mem) do
            if a ~= b then
                for _, wa in ipairs(a.ws) do
                    for _, wb in ipairs(b.ws) do
                        local r1 = form(D.WS[wa].props, D.WS[wb].props);
                        if r1 then
                            add(r1, 2, { a, b }, string.format('%s > %s', D.WS[wa].name, D.WS[wb].name));
                            for _, c in ipairs(mem) do
                                if c ~= a and c ~= b then
                                    for _, wc in ipairs(c.ws) do
                                        local r2 = form({ r1 }, D.WS[wc].props);
                                        if r2 then
                                            add(r2, 3, { a, b, c }, string.format('%s > %s (%s) > %s',
                                                D.WS[wa].name, D.WS[wb].name, SC[r1].name, D.WS[wc].name));
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local order = {};
    for sc, r in pairs(results) do
        r.sc = sc;
        for _, steps in ipairs({ 2, 3 }) do
            local routes = {};
            for _, route in pairs(r[steps]) do routes[#routes + 1] = route; end
            table.sort(routes, function (x, y) return x.key < y.key; end);
            r[steps] = routes;
        end
        order[#order + 1] = r;
    end
    table.sort(order, function (x, y)
        if SC[x.sc].tier ~= SC[y.sc].tier then return SC[x.sc].tier > SC[y.sc].tier; end
        return SC[x.sc].name < SC[y.sc].name;
    end);
    S.plan = order;
end

local function burst_text(sc)
    local parts = {};
    for _, e in ipairs(SC[sc].el) do
        parts[#parts + 1] = NUKE[e] and string.format('%s (%s)', e, NUKE[e]) or e;
    end
    return table.concat(parts, ', ');
end

local function route_has(route, idx)
    if idx == 0 then return true; end
    local m = S.members[idx];
    for _, x in ipairs(route.members) do
        if x == m then return true; end
    end
    return false;
end

-----------------------------------------------------------------------------------------------
-- Chat output
-----------------------------------------------------------------------------------------------
local function msg(text)
    print(chat.header(addon.name):append(chat.message(text)));
end

local function print_plan()
    if S.plan == nil then
        compute_plan();
    end
    if #S.plan == 0 then
        msg('No skillchains with this party and these weapon skills.');
        return;
    end
    for _, r in ipairs(S.plan) do
        local info = SC[r.sc];
        msg(string.format('%s (Lv%d) - burst: %s', info.name, info.tier, burst_text(r.sc)));
        local shown = 0;
        for _, steps in ipairs({ 2, 3 }) do
            for _, route in ipairs(r[steps]) do
                if shown < 3 then
                    msg(string.format('   %s: %s', route.key, route.combos[1]));
                    shown = shown + 1;
                end
            end
        end
    end
end

-----------------------------------------------------------------------------------------------
-- Window
-----------------------------------------------------------------------------------------------
local function draw_members()
    local flags = bit.bor(ImGuiTableFlags_BordersInnerH or 0, ImGuiTableFlags_RowBg or 0, ImGuiTableFlags_SizingFixedFit or 0);
    if imgui.BeginTable == nil or not imgui.BeginTable('##scplan_party', 4, flags) then
        return;
    end
    imgui.TableSetupColumn('Use');
    imgui.TableSetupColumn('Member');
    imgui.TableSetupColumn('Weapon');
    imgui.TableSetupColumn('Weapon skills', ImGuiTableColumnFlags_WidthStretch or 0);
    imgui.TableHeadersRow();
    local changed = false;
    for i, m in ipairs(S.members) do
        imgui.TableNextRow();
        imgui.TableNextColumn();
        if imgui.Checkbox('##use' .. i, m.use) then changed = true; end
        imgui.TableNextColumn();
        imgui.Text(string.format('%s  %s%d%s', m.name, m.job, m.level or 0,
            m.sjob and string.format('/%s%d', m.sjob, m.slevel or 0) or ''));
        imgui.TableNextColumn();
        local label;
        if m.est then
            label = (WEAPON_LABEL[m.shownWeapon] or tostring(m.shownWeapon)) .. ' (est.)';
        else
            label = m.me and 'Your list' or 'Server list';
        end
        imgui.SetNextItemWidth(160);
        if imgui.BeginCombo('##wpn' .. i, label) then
            local hasList = m.me or S.serverWs[m.key] ~= nil;
            if hasList and imgui.Selectable(m.me and 'Your list' or 'Server list', m.weapon == nil) then
                m.weapon = nil; changed = true;
            end
            for _, w in ipairs(weapon_choices(m)) do
                if imgui.Selectable((WEAPON_LABEL[w] or w) .. ' (est.)', m.weapon == w) then
                    m.weapon = w; changed = true;
                end
            end
            imgui.EndCombo();
        end
        imgui.TableNextColumn();
        local names = {};
        for _, id in ipairs(m.ws or {}) do names[#names + 1] = D.WS[id].name; end
        local text = #names > 0 and table.concat(names, ', ') or '(none)';
        if m.est then
            imgui.TextColored({ 1.0, 0.8, 0.4, 1.0 }, text);
            if imgui.IsItemHovered() then
                imgui.SetTooltip('Estimate: ' .. tostring(m.source) .. (S.serverErr[m.key] and ('\nServer: ' .. S.serverErr[m.key]) or ''));
            end
        else
            imgui.TextWrapped(text);
        end
    end
    imgui.EndTable();
    if changed then
        compute_plan();
    end
end

local function draw_filters()
    if imgui.Checkbox('2-step', S.show2) then end
    imgui.SameLine();
    if imgui.Checkbox('3-step', S.show3) then end
    imgui.SameLine();
    imgui.SetNextItemWidth(110);
    local tiers = { 'Any level', 'Level 2+', 'Level 3+' };
    if imgui.BeginCombo('##tier', tiers[S.minTier]) then
        for i, t in ipairs(tiers) do
            if imgui.Selectable(t, S.minTier == i) then S.minTier = i; end
        end
        imgui.EndCombo();
    end
    imgui.SameLine();
    imgui.SetNextItemWidth(150);
    local mustLabel = S.must == 0 and 'Anyone' or ('With ' .. (S.members[S.must] and S.members[S.must].name or '?'));
    if imgui.BeginCombo('##must', mustLabel) then
        if imgui.Selectable('Anyone', S.must == 0) then S.must = 0; end
        for i, m in ipairs(S.members) do
            if imgui.Selectable('With ' .. m.name, S.must == i) then S.must = i; end
        end
        imgui.EndCombo();
    end
end

local function draw_plan()
    if S.plan == nil or #S.plan == 0 then
        imgui.TextDisabled('No skillchains with this party and these weapon skills.');
        return;
    end
    local any = false;
    for _, r in ipairs(S.plan) do
        local info = SC[r.sc];
        if info.tier >= S.minTier then
            local lists = {};
            if S.show2[1] then lists[#lists + 1] = 2; end
            if S.show3[1] then lists[#lists + 1] = 3; end
            local routes = {};
            for _, steps in ipairs(lists) do
                for _, route in ipairs(r[steps]) do
                    if route_has(route, S.must) then routes[#routes + 1] = { steps = steps, route = route }; end
                end
            end
            if #routes > 0 then
                any = true;
                imgui.PushStyleColor(ImGuiCol_Text, TIER_COLOR[info.tier]);
                local open = imgui.CollapsingHeader(string.format('%s  (Lv%d)  -  burst: %s  -  %d ways##sc%d',
                    info.name, info.tier, burst_text(r.sc), #routes, r.sc));
                imgui.PopStyleColor();
                if open then
                    imgui.Indent(10);
                    for _, e in ipairs(routes) do
                        local route = e.route;
                        if imgui.TreeNode(string.format('%d-step: %s  (%d)##%d_%s', e.steps, route.key, #route.combos, r.sc, route.key)) then
                            for _, c in ipairs(route.combos) do
                                imgui.Text('  - ' .. c);
                            end
                            imgui.TreePop();
                        end
                    end
                    imgui.Unindent(10);
                end
            end
        end
    end
    if not any then
        imgui.TextDisabled('Nothing matches these filters.');
    end
end

local function draw()
    if not S.open[1] then
        return;
    end
    imgui.SetNextWindowSize({ 640, 520 }, ImGuiCond_FirstUseEver);
    if imgui.Begin('Skillchain planner', S.open) then
        if imgui.Button('Refresh') and not S.busy then
            refresh();
        end
        imgui.SameLine();
        if imgui.Button('Print to chat') then
            print_plan();
        end
        imgui.SameLine();
        imgui.TextDisabled(S.status);
        imgui.Separator();
        draw_members();
        imgui.Spacing();
        draw_filters();
        imgui.TextDisabled('Opener first. Close 3 to 10 seconds after the opener lands; a 3rd step needs the 2nd to make a skillchain.');
        imgui.Separator();
        imgui.BeginChild('##scplan_results', { 0, 0 });
        draw_plan();
        imgui.EndChild();
    end
    imgui.End();
end

-----------------------------------------------------------------------------------------------
-- Events
-----------------------------------------------------------------------------------------------
ashita.events.register('command', 'scplan_command', function (e)
    local args = e.command:args();
    if #args == 0 or (args[1]:lower() ~= '/scplan' and args[1]:lower() ~= '/scp') then
        return;
    end
    e.blocked = true;
    local sub = args[2] and args[2]:lower() or '';
    if sub == '' then
        S.open[1] = not S.open[1];
        if S.open[1] and not S.busy then
            refresh();
        end
    elseif sub == 'refresh' then
        S.open[1] = true;
        if not S.busy then refresh(); end
    elseif sub == 'print' then
        refresh_party();
        compute_plan();
        print_plan();
    else
        msg('Use /scplan (window), /scplan refresh or /scplan print.');
    end
end);

ashita.events.register('text_in', 'scplan_text_in', function (e)
    if on_text(e.message) then
        e.blocked = true;
    end
end);

ashita.events.register('packet_in', 'scplan_packet_in', function (e)
    if e.id == 0x00B then
        Q.zoning = true;
    elseif e.id == 0x00A then
        Q.zoning = false;
        Q.settleUntil = now() + 2.0;
    end
end);

ashita.events.register('d3d_present', 'scplan_present', function ()
    pump();
    draw();
end);
