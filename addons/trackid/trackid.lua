--[[
* trackid - Start Wide Scan tracking of a mob by its ID, without opening the scan list.
*
* Usage (also available as /tid):
*   /trackid <id>                    Track a mob now. <id> is the 3-digit hex index (0D3),
*                                    a full decimal mob ID (17219795) or the number the game shows (#251, the last digits of the full ID),
*                                    or a decimal index (dec147).
*   /trackid t                       Track your current target.
*   /trackid id                      Show your current target's ID (hex index and full ID).
*   /trackid ui                      Open or close the window with the NMs of the zone you are in. One click watches an NM and its
*                                    placeholders, one click on the same button takes them off again.
*   /trackid search <name>           Find mob IDs by (part of) a name, e.g. /trackid search leaping.
*   /trackid stop                    Stop tracking.
*   /trackid watch add <ids> [label] Watch one or more IDs (comma separated) in the current zone.
*   /trackid watch add <name>        Watch every spawn point of a mob in the current zone.
*   /trackid watch remove <ids>      Stop watching IDs in the current zone.
*   /trackid watch list              Show the watch list.
*   /trackid watch clear             Clear the watch list for the current zone (or 'all').
*   /trackid watch on | off          Turn the background scan on or off.
*   /trackid watch interval <sec>    Seconds between scans (default 5).
*   /trackid autotrack on | off      Start tracking a watched mob when it shows up (default on).
*   /trackid sound on | off          Play a sound on alerts (default on).
*   /trackid overlay on | off        Show the small distance/direction window (default on).
*
*   /trackid pull <ids>              Put mobs of this zone on your squad camp's pull list (comma or space separated).
*   /trackid pull t                  The same with your current target.
*   /trackid pull watch              The same with every mob you watch in this zone.
*   /trackid pull off                Take every ID off the pull list; monster names picked in the Squads menu stay.
*
*   /trackid scan                    List what Wide Scan sees right now, with IDs and distances.
*   /trackid debug                   Print the Wide Scan packets as they come and go.
*
* Wide Scan rules come from the server: the mob must be spawned and inside your Wide Scan
* range (150 yalms for any job on XI Forever, more for RNG/BST 20+). The server ignores
* requests that fail these checks without saying so, so this addon waits for the server's
* tracking update, and when none comes it runs a scan to tell you why.
--]]

addon.name    = 'trackid';
addon.author  = 'Claude for Anil';
addon.version = '1.2';
addon.desc    = 'Wide Scan track a mob by its ID, with an optional watch list.';
addon.link    = '';

require 'common';

local chat     = require 'chat';
local imgui    = require 'imgui';
local settings = require 'settings';

local default_settings = T{
    watch_enabled  = true,
    watch_interval = 5,
    autotrack      = true,
    sound          = true,
    overlay        = true,
    window         = false, -- the NM window is open
    watch          = T{ }, -- array of T{ zone = <zone id>, index = <target index>, label = <string> }
};

local trackid = T{
    settings = settings.load(default_settings),

    tracking = nil,      -- T{ index, x, y, z, last }
    pending  = nil,      -- T{ index, deadline, quiet }
    scan     = nil,      -- T{ started, found = { [index] = T{ level, dx, dz } } }
    user_scan_until = 0, -- the player opened Wide Scan themselves; do not hide those results
    next_scan = 0,
    zone_hold = 0,       -- no scans right after zoning
    present  = T{ },     -- [index] = true while a watched mob is in the scan list
    last_seen = T{ },    -- [index] = T{ level, dx, dz, at }
    overlay_open = T{ true, },
    window_open  = T{ true, },
    say_queue = T{ },    -- squad commands waiting to be sent
    say_at    = 0,       -- when the last one went out
};

settings.register('settings', 'settings_update', function (s)
    if (s ~= nil) then
        trackid.settings = s;
    end
    trackid.present = T{ };
    trackid.last_seen = T{ };
end);

--[[ Helpers ]]--

local function now()
    return ashita.time.get_tick64() / 1000;
end

local function msg(text)
    print(chat.header(addon.name):append(chat.message(text)));
end

local function ok(text)
    print(chat.header(addon.name):append(chat.success(text)));
end

local function warn(text)
    print(chat.header(addon.name):append(chat.warning(text)));
end

local function err(text)
    print(chat.header(addon.name):append(chat.error(text)));
end

local function hex(index)
    return ('%03X'):fmt(index);
end

-- Target index of the current target (or nil).
local function target_index()
    local t = AshitaCore:GetMemoryManager():GetTarget();
    local idx = t:GetTargetIndex(t:GetIsSubTargetActive() == 0 and 0 or 1);
    if (idx == nil or idx == 0) then return nil; end
    return idx;
end

local function current_zone()
    return AshitaCore:GetMemoryManager():GetParty():GetMemberZone(0);
end

local function zone_name(id)
    return AshitaCore:GetResourceManager():GetString('zones.names', id) or ('zone ' .. tostring(id));
end

local function play_alert()
    if (trackid.settings.sound) then
        ashita.misc.play_sound(addon.path:append('\\sounds\\alert.wav'));
    end
end

local function watch_entry(index, zone)
    zone = zone or current_zone();
    for i, w in ipairs(trackid.settings.watch) do
        if (w.zone == zone and w.index == index) then
            return w, i;
        end
    end
    return nil, nil;
end

--[[ Mob data (data\z<zone>.lua, built from the server's mob lists by tools\gen_mobdata.py) ]]--

local mobdata = T{ zones = T{ }, names = nil };

local function zone_data(zone)
    if (mobdata.zones[zone] == nil) then
        local f = loadfile(addon.path:append(('\\data\\z%d.lua'):fmt(zone)));
        local ok_, d = false, nil;
        if (f ~= nil) then ok_, d = pcall(f); end
        mobdata.zones[zone] = (ok_ and type(d) == 'table') and d or false;
    end
    return mobdata.zones[zone] or nil;
end

local function name_index()
    if (mobdata.names == nil) then
        local f = loadfile(addon.path:append('\\data\\names.lua'));
        local ok_, d = false, nil;
        if (f ~= nil) then ok_, d = pcall(f); end
        mobdata.names = (ok_ and type(d) == 'table') and d or false;
    end
    return mobdata.names or nil;
end

local function data_name(index, zone)
    local d = zone_data(zone or AshitaCore:GetMemoryManager():GetParty():GetMemberZone(0));
    local m = d and d.mobs[index];
    return m and m[1] or nil;
end

-- A readable name for an index: watch label, then the client's entity name, then the hex ID.
local function display_name(index)
    local w = watch_entry(index);
    local name = nil;
    if (w ~= nil and w.label ~= nil and w.label ~= '') then
        name = w.label;
    else
        local ok_, n = pcall(function () return AshitaCore:GetMemoryManager():GetEntity():GetName(index); end);
        if (ok_ and n ~= nil and n ~= '') then
            name = n;
        else
            name = data_name(index);
        end
    end
    if (name ~= nil) then
        return ('%s (%s)'):fmt(name, hex(index));
    end
    return hex(index);
end

local compass = { 'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW' };

-- dx = east/west offset, dz = north/south offset (server coordinates, north is +z).
local function direction(dx, dz)
    if (dx == 0 and dz == 0) then
        return '';
    end
    local deg = math.deg(math.atan2(dx, dz)) % 360;
    return compass[(math.floor((deg + 22.5) / 45) % 8) + 1];
end

--[[
* Parses an ID typed by the player and returns the 12-bit target index, or nil.
*   0D3, D3, 0x0D3  -> hex index
*   #251            -> last digits of the full decimal ID, in the current zone
*   dec147          -> decimal index
*   17219795        -> full decimal mob ID (5+ digits); the index is the low 12 bits
--]]
-- The game shows mobs by the last digits of their full decimal ID (17199251 shows as 251).
-- Full ID = 0x01000000 + zone * 0x1000 + index, so a 3-digit tail matches about four indexes
-- in a zone. Returns them, the most likely first: your target, then mobs the client has
-- loaded, then the rest from low to high (mobs come before NPCs in a zone's ID range).
local function tail_candidates(tail, digits)
    local base = 0x01000000 + current_zone() * 0x1000;
    local mod = 10 ^ digits;
    local ent = AshitaCore:GetMemoryManager():GetEntity();
    local ti = target_index();
    local first, loaded, rest = T{ }, T{ }, T{ };
    for i = 1, 0xFFF do
        if ((base + i) % mod == tail) then
            local sid = 0;
            pcall(function () sid = ent:GetServerId(i) or 0; end);
            if (i == ti) then
                first:append(i);
            elseif (sid == base + i) then
                loaded:append(i);
            else
                rest:append(i);
            end
        end
    end
    for _, v in ipairs(loaded) do first:append(v); end
    for _, v in ipairs(rest) do first:append(v); end
    return first;
end

local function parse_id(s)
    if (s == nil) then return nil; end
    s = s:lower():gsub('%s', '');
    local n = nil;
    if (s:match('^0x%x+$')) then
        n = tonumber(s:sub(3), 16);
    elseif (s:match('^#%d%d?%d?%d?$')) then
        local c = tail_candidates(tonumber(s:sub(2), 10), #s - 1);
        if (#c == 0) then return nil; end
        local alts = T{ };
        for i = 2, #c do alts:append(c[i]); end
        return c[1], alts;
    elseif (s:match('^#%d+$')) then
        n = bit.band(tonumber(s:sub(2), 10), 0xFFF);
    elseif (s:match('^dec%d+$')) then
        n = tonumber(s:sub(4), 10);
    elseif (s:match('^%d%d%d%d%d+$')) then
        n = bit.band(tonumber(s, 10), 0xFFF);
    elseif (s:match('^%x%x?%x?%x?$')) then
        n = tonumber(s, 16);
    end
    if (n == nil or n < 1 or n > 0xFFF) then
        return nil;
    end
    return n;
end

local function parse_id_list(s)
    local out = T{ };
    for part in s:gmatch('[^,]+') do
        local n = parse_id(part);
        if (n == nil) then
            return nil, part;
        end
        out:append(n);
    end
    return out, nil;
end

--[[ Packets ]]--

-- Client -> server packets are 8 bytes: id, size (2 words << 1), 2 sync bytes, 4 data bytes.
local function send_track(index, quiet, alts)
    local packet = { 0xF5, 0x04, 0x00, 0x00, bit.band(index, 0xFF), bit.band(bit.rshift(index, 8), 0xFF), 0x00, 0x00 };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0xF5, packet);
    trackid.pending = T{ index = index, deadline = now() + 4, quiet = quiet, alts = alts };
end

local function send_stop()
    local packet = { 0xF6, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0xF6, packet);
end

local function send_scan(purpose, index)
    local packet = { 0xF4, 0x04, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00 };
    AshitaCore:GetPacketManager():AddOutgoingPacket(0xF4, packet);
    trackid.scan = T{ started = now(), found = T{ }, purpose = purpose, index = index };
    trackid.next_scan = now() + math.max(2, trackid.settings.watch_interval);
end

--[[ Watch logic ]]--

local function zone_watch()
    local zone = current_zone();
    local out = T{ };
    for _, w in ipairs(trackid.settings.watch) do
        if (w.zone == zone) then
            out:append(w);
        end
    end
    return out;
end

local function report_scan(scan)
    local found = scan.found;
    local count = 0;
    for _ in pairs(found) do count = count + 1; end

    if (scan.purpose == 'diagnose') then
        local idx = scan.index;
        local f = found[idx];
        if (f == nil and scan.alts ~= nil) then
            for _, a in ipairs(scan.alts) do
                if (found[a] ~= nil and found[a].type == 2) then
                    msg(('%s is not in range, but %s ends in the same digits and is. Tracking that one.'):fmt(hex(idx), hex(a)));
                    send_track(a, false);
                    return;
                end
            end
        end
        if (count == 0) then
            err('Wide Scan came back empty, so the server gives you no Wide Scan range right now. Try the game\'s own Wide Scan to compare.');
        elseif (f ~= nil) then
            local dist = math.sqrt(f.dx * f.dx + f.dz * f.dz);
            err(('%s IS in the scan list (Lv.%d, %d yalms %s), but the server did not start tracking it. Run /trackid debug and try again, then send me what it prints.'):fmt(display_name(idx), f.level, math.floor(dist + 0.5), direction(f.dx, f.dz)));
        else
            err(('%s is not in the scan list (the scan found %d other entries). Either nothing with that ID is spawned and in range, or the ID is not the one the game uses.'):fmt(display_name(idx), count));
            local ti = target_index();
            if (ti ~= nil and ti ~= idx) then
                msg(('Your current target %s has ID %s. To track it: /trackid %s  (or /trackid t)'):fmt(display_name(ti), hex(ti), hex(ti)));
            else
                msg('Target the mob and type /trackid t, or /trackid scan to see the IDs in range.');
            end
        end
    elseif (scan.purpose == 'list') then
        local rows = T{ };
        for idx, f in pairs(found) do
            if (f.type == 2) then
                rows:append(T{ index = idx, f = f, dist = math.sqrt(f.dx * f.dx + f.dz * f.dz) });
            end
        end
        table.sort(rows, function (a, b) return a.dist < b.dist; end);
        msg(('Wide Scan sees %d mobs (%d entries in total), nearest first:'):fmt(#rows, count));
        for i, r in ipairs(rows) do
            if (i > 40) then
                msg(('...and %d more.'):fmt(#rows - 40));
                break;
            end
            print(chat.header(addon.name):append(chat.success(hex(r.index))):append(chat.message(('  Lv.%d  %d yalms %s  %s'):fmt(r.f.level, math.floor(r.dist + 0.5), direction(r.f.dx, r.f.dz), display_name(r.index)))));
        end
    end
end

local function finish_scan()
    local scan = trackid.scan;
    local found = scan.found;
    trackid.scan = nil;
    report_scan(scan);

    local to_track = nil;
    for _, w in ipairs(zone_watch()) do
        local f = found[w.index];
        if (f ~= nil) then
            trackid.last_seen[w.index] = T{ level = f.level, dx = f.dx, dz = f.dz, at = now() };
            if (not trackid.present[w.index]) then
                trackid.present[w.index] = true;
                local dist = math.sqrt(f.dx * f.dx + f.dz * f.dz);
                ok(('%s is in Wide Scan range: Lv.%d, about %d yalms %s.'):fmt(display_name(w.index), f.level, math.floor(dist + 0.5), direction(f.dx, f.dz)));
                play_alert();
                if (to_track == nil) then
                    to_track = w.index;
                end
            end
        else
            trackid.present[w.index] = nil;
        end
    end

    if (to_track ~= nil and trackid.settings.autotrack and trackid.tracking == nil and trackid.pending == nil) then
        send_track(to_track, false);
    end
end

--[[ Commands ]]--

-- Mobs in the zone whose name contains text, grouped by name: T{ T{ name, lo, hi, nm, ids = T{ } } }
local function find_in_zone(zone, text)
    local d = zone_data(zone);
    if (d == nil) then return nil; end
    local groups, order = T{ }, T{ };
    local idxs = T{ };
    for idx in pairs(d.mobs) do idxs:append(idx); end
    table.sort(idxs);
    for _, idx in ipairs(idxs) do
        local m = d.mobs[idx];
        if (m[1]:lower():find(text, 1, true)) then
            local g = groups[m[1]];
            if (g == nil) then
                g = T{ name = m[1], lo = m[2], hi = m[3], nm = m[4] == 1, ids = T{ } };
                groups[m[1]] = g;
                order:append(g);
            end
            g.lo = math.min(g.lo, m[2]);
            g.hi = math.max(g.hi, m[3]);
            g.ids:append(idx);
        end
    end
    return order, d;
end

local function cmd_search(text)
    text = (text or ''):lower():gsub('^%s+', ''):gsub('%s+$', '');
    if (#text < 2) then
        err('Usage: /trackid search <part of a name>, for example /trackid search leaping');
        return;
    end
    local zone = current_zone();
    local found, d = find_in_zone(zone, text);
    if (d == nil) then
        err('No mob data for this zone (data\\z' .. zone .. '.lua is missing).');
    end

    if (found ~= nil and #found > 0) then
        msg(('Mobs in %s matching "%s":'):fmt(zone_name(zone), text));
        for i, g in ipairs(found) do
            if (i > 12) then
                msg(('...and %d more names. Type more of the name to narrow it down.'):fmt(#found - 12));
                break;
            end
            local ids = T{ };
            for j, idx in ipairs(g.ids) do
                if (j > 16) then ids:append(('+%d more'):fmt(#g.ids - 16)); break; end
                ids:append(hex(idx));
            end
            local lv = (g.lo == g.hi) and ('Lv.%d'):fmt(g.lo) or ('Lv.%d-%d'):fmt(g.lo, g.hi);
            print(chat.header(addon.name):append(chat.success(g.name)):append(chat.message((' (%s%s): '):fmt(g.nm and 'NM, ' or '', lv))):append(chat.color1(2, table.concat(ids, ', '))));

            -- For an NM, name the placeholders that share its spawn.
            if (g.nm and #g.ids <= 6) then
                for _, idx in ipairs(g.ids) do
                    local slot = d.mobs[idx][5];
                    if (slot ~= nil and slot > 0 and d.slots[slot] ~= nil) then
                        local ph = T{ };
                        for _, o in ipairs(d.slots[slot]) do
                            if (d.mobs[o] ~= nil and d.mobs[o][1] ~= g.name) then
                                ph:append(('%s %s'):fmt(d.mobs[o][1], hex(o)));
                            end
                        end
                        if (#ph > 0) then
                            print(chat.header(addon.name):append(chat.message(('   %s pops in place of: %s'):fmt(hex(idx), table.concat(ph, ', ')))));
                        end
                    end
                end
            end
        end
        msg('Track one with /trackid <id>, or watch them all with /trackid watch add <name>.');
        return;
    end

    -- Not in this zone: say where it lives.
    local names = name_index();
    if (names == nil) then
        err(('Nothing in %s matches "%s".'):fmt(zone_name(zone), text));
        return;
    end
    local hits = T{ };
    for n, zones in pairs(names) do
        if (n:find(text, 1, true)) then hits:append(T{ n = n, zones = zones }); end
    end
    table.sort(hits, function (a, b) return a.n < b.n; end);
    if (#hits == 0) then
        err(('No mob anywhere matches "%s".'):fmt(text));
        return;
    end
    msg(('Nothing in %s matches "%s". Found elsewhere:'):fmt(zone_name(zone), text));
    for i, h in ipairs(hits) do
        if (i > 10) then
            msg(('...and %d more names.'):fmt(#hits - 10));
            break;
        end
        local zn = T{ };
        for j, z in ipairs(h.zones) do
            if (j > 6) then zn:append('...'); break; end
            zn:append(zone_name(z));
        end
        -- names.lua keys are lower case; use the zone data for the real spelling
        local nice = h.n;
        local zd = zone_data(h.zones[1]);
        if (zd ~= nil) then
            for _, m in pairs(zd.mobs) do
                if (m[1]:lower() == h.n) then nice = m[1]; break; end
            end
        end
        print(chat.header(addon.name):append(chat.success(nice)):append(chat.message(': ' .. table.concat(zn, ', '))));
    end
end

--[[ The squad's pull list (!squad camp want, squad.lua and squad_camp_ids.lua on the server) ]]--

local SAY_GAP  = 2.5; -- the game drops a chat line that comes too soon after another one
local SAY_IDS  = 16;  -- IDs in one line

local function send_squad()
    if (#trackid.say_queue == 0 or now() - trackid.say_at < SAY_GAP) then return; end
    trackid.say_at = now();
    AshitaCore:GetChatManager():QueueCommand(1, table.remove(trackid.say_queue, 1));
end

local function pull_add(ids)
    local names, seen, part = T{ }, T{ }, T{ };
    local function flush()
        if (#part > 0) then
            trackid.say_queue:append('/say !squad camp want add ' .. table.concat(part, ','));
            part = T{ };
        end
    end
    for _, idx in ipairs(ids) do
        if (not seen[idx]) then
            seen[idx] = true;
            names:append(display_name(idx));
            part:append('#' .. hex(idx));
            if (#part == SAY_IDS) then flush(); end
        end
    end
    flush();
    local more = #names > 8 and (' and %d more'):fmt(#names - 8) or '';
    msg(('To the squad\'s pull list: %s%s.'):fmt(table.concat(names, ', ', 1, math.min(#names, 8)), more));
    send_squad();
end

-- One typed ID for the pull list. Unlike tracking, this never guesses: a full ID of another zone is refused, and so is a
-- number the game shows (#251) that fits several mobs here, unless one of them is your target.
local function parse_pull_id(s)
    local full = s:match('^#?(%d%d%d%d%d+)$');
    if (full ~= nil) then
        local id = tonumber(full, 10);
        if (math.floor(id / 0x1000) ~= 0x1000 + current_zone()) then
            return nil, s .. ' is not a mob of this zone.';
        end
    elseif (s:match('^#%d%d?%d?%d?$')) then
        local all, mobs, d = tail_candidates(tonumber(s:sub(2), 10), #s - 1), T{ }, zone_data(current_zone());
        for _, i in ipairs(all) do
            if (d == nil or d.mobs[i] ~= nil) then mobs:append(i); end
        end
        if (#mobs == 0) then
            return nil, 'No mob of this zone shows as ' .. s .. '.';
        end
        if (#mobs > 1 and mobs[1] ~= target_index()) then
            local list = T{ };
            for _, i in ipairs(mobs) do list:append(display_name(i)); end
            return nil, ('%s fits %d mobs here: %s. Use the hex ID, or target it and type /trackid pull t'):fmt(s, #mobs, table.concat(list, ', '));
        end
        return mobs[1];
    end
    local n = parse_id(s);
    if (n == nil) then
        return nil, 'Not a valid ID: ' .. s .. '. Try 0D3 (hex), #251 (the number the game shows) or 17219795 (full ID).';
    end
    return n;
end

local function cmd_pull(args)
    local sub = (args[3] or ''):lower();
    if (sub == '') then
        err('Usage: /trackid pull <ids> | t | watch | off');
        return;
    end

    if (sub == 'off') then
        trackid.say_queue = T{ '/say !squad camp want remove ids' };
        msg('Taking the IDs off the squad\'s pull list. Names on it stay.');
        send_squad();
        return;
    end

    if (sub == 't' or sub == 'target') then
        local ti = target_index();
        if (ti == nil) then
            err('You have no target.');
            return;
        end
        pull_add({ ti });
        return;
    end

    local ids = T{ };
    if (sub == 'watch') then
        for _, w in ipairs(zone_watch()) do ids:append(w.index); end
        if (#ids == 0) then
            err('You watch nothing in ' .. zone_name(current_zone()) .. '. Add with /trackid watch add <ids or name>');
            return;
        end
    else
        for part in table.concat(args, ',', 3):gmatch('[^,]+') do
            local n, why = parse_pull_id(part);
            if (n == nil) then
                err(why .. ' Nothing was sent.');
                return;
            end
            ids:append(n);
        end
        if (#ids == 0) then
            err('Usage: /trackid pull <ids> | t | watch | off');
            return;
        end
    end
    pull_add(ids);
end

local function print_help()
    msg('Commands (/trackid or /tid):');
    local cmds = {
        { '<id>', 'Track a mob now. 0D3 = hex ID, #251 = the number the game shows, 17219795 = full ID.' },
        { 't', 'Track your current target.' },
        { 'id', 'Show your current target\'s ID.' },
        { 'ui', 'Open or close the window with this zone\'s NMs: one click watches an NM and its placeholders.' },
        { 'stop', 'Stop tracking.' },
        { 'watch add <ids> [label]', 'Watch IDs in this zone, comma separated (0D3,15D Stray Mary).' },
        { 'watch remove <ids>', 'Stop watching IDs in this zone.' },
        { 'watch list', 'Show the watch list.' },
        { 'watch clear [all]', 'Clear this zone\'s watch list, or every zone\'s.' },
        { 'watch on | off', 'Turn the background scan on or off.' },
        { 'watch interval <sec>', 'Seconds between scans.' },
        { 'autotrack on | off', 'Track a watched mob as soon as it shows up.' },
        { 'sound on | off', 'Alert sound.' },
        { 'overlay on | off', 'Distance and direction window.' },
        { 'search <name>', 'Find mob IDs by name in this zone (or which zones have it).' },
        { 'pull <ids> | t | watch', 'Put IDs, your target or this zone\'s watch list on your squad camp\'s pull list.' },
        { 'pull off', 'Take every ID off that list (names stay).' },
        { 'scan', 'List the mobs Wide Scan sees, with IDs and distances.' },
        { 'debug', 'Print Wide Scan packets (toggle).' },
    };
    for _, c in ipairs(cmds) do
        print(chat.header(addon.name):append(chat.success('/trackid ' .. c[1])):append(chat.message(' - ' .. c[2])));
    end
end

local function on_off(v)
    if (v == nil) then return nil; end
    v = v:lower();
    if (v == 'on' or v == 'true' or v == '1') then return true; end
    if (v == 'off' or v == 'false' or v == '0') then return false; end
    return nil;
end

local function cmd_watch(args)
    local sub = (args[3] or 'list'):lower();
    local zone = current_zone();

    if (sub == 'add') then
        if (args[4] == nil) then
            err('Usage: /trackid watch add <ids> [label], or /trackid watch add <name>');
            return;
        end
        local ids, bad = parse_id_list(args[4]);
        local label = table.concat(args, ' ', 5);
        if (ids == nil) then
            -- Not IDs: treat the rest as a mob name in this zone.
            local text = table.concat(args, ' ', 4):lower();
            local found = find_in_zone(zone, text);
            local pick = nil;
            if (found ~= nil) then
                for _, g in ipairs(found) do
                    if (g.name:lower() == text) then pick = g; end
                end
                if (pick == nil and #found == 1) then pick = found[1]; end
            end
            if (pick == nil) then
                if (found ~= nil and #found > 1) then
                    err(('"%s" matches %d names here. Use the full name or IDs (see /trackid search %s).'):fmt(text, #found, text));
                else
                    err('Not a valid ID or a mob name in this zone: ' .. tostring(bad));
                end
                return;
            end
            if (#pick.ids > 30) then
                err(('%s has %d spawns here; that is too many to watch. Pick IDs from /trackid search.'):fmt(pick.name, #pick.ids));
                return;
            end
            ids, label = pick.ids, pick.name;
        end
        for _, idx in ipairs(ids) do
            local w = watch_entry(idx, zone);
            if (w ~= nil) then
                w.label = label;
            else
                trackid.settings.watch:append(T{ zone = zone, index = idx, label = label });
            end
            msg(('Watching %s in %s.'):fmt(display_name(idx), zone_name(zone)));
        end
        settings.save();
        if (not trackid.settings.watch_enabled) then
            warn('The watch scan is off. Turn it on with /trackid watch on');
        end
        trackid.next_scan = 0;
        return;
    end

    if (sub == 'remove' or sub == 'rm' or sub == 'del') then
        local ids, bad = parse_id_list(args[4] or '');
        if (ids == nil or #ids == 0) then
            err('Not a valid ID: ' .. tostring(bad or args[4]));
            return;
        end
        for _, idx in ipairs(ids) do
            local w, i = watch_entry(idx, zone);
            if (i ~= nil) then
                table.remove(trackid.settings.watch, i);
                trackid.present[idx] = nil;
                msg('Removed ' .. hex(idx) .. '.');
            else
                warn(hex(idx) .. ' is not on this zone\'s watch list.');
            end
        end
        settings.save();
        return;
    end

    if (sub == 'clear') then
        if (args[4] ~= nil and args[4]:lower() == 'all') then
            trackid.settings.watch = T{ };
            msg('Cleared the whole watch list.');
        else
            local keep = T{ };
            for _, w in ipairs(trackid.settings.watch) do
                if (w.zone ~= zone) then keep:append(w); end
            end
            trackid.settings.watch = keep;
            msg('Cleared the watch list for ' .. zone_name(zone) .. '.');
        end
        trackid.present = T{ };
        settings.save();
        return;
    end

    local flag = on_off(sub);
    if (flag ~= nil) then
        trackid.settings.watch_enabled = flag;
        trackid.next_scan = 0;
        settings.save();
        msg('Watch scan ' .. (flag and 'on' or 'off') .. '.');
        return;
    end

    if (sub == 'interval') then
        local n = tonumber(args[4] or '');
        if (n == nil or n < 2) then
            err('Usage: /trackid watch interval <seconds, 2 or more>');
            return;
        end
        trackid.settings.watch_interval = n;
        settings.save();
        msg(('Scanning every %d seconds.'):fmt(n));
        return;
    end

    -- list
    if (#trackid.settings.watch == 0) then
        msg('The watch list is empty. Add with /trackid watch add 0D3 Stray Mary');
        return;
    end
    msg(('Watch list (scan %s, every %ds):'):fmt(trackid.settings.watch_enabled and 'on' or 'off', trackid.settings.watch_interval));
    for _, w in ipairs(trackid.settings.watch) do
        local here = w.zone == zone;
        local state = here and (trackid.present[w.index] and ' - in range' or ' - not in range') or '';
        local label = (w.label ~= nil and w.label ~= '') and (' ' .. w.label) or '';
        print(chat.header(addon.name):append(chat.success(hex(w.index))):append(chat.message(label .. ' [' .. zone_name(w.zone) .. ']' .. state)));
    end
end

ashita.events.register('command', 'command_cb', function (e)
    local args = e.command:args();
    if (#args == 0 or not args[1]:lower():any('/trackid', '/tid')) then
        return;
    end
    e.blocked = true;

    local sub = (args[2] or 'help'):lower();

    if (sub == 'help') then
        print_help();
        return;
    end

    if (sub == 'stop') then
        send_stop();
        trackid.tracking = nil;
        trackid.pending = nil;
        msg('Stopped tracking.');
        return;
    end

    if (sub == 'ui') then
        trackid.settings.window = not trackid.settings.window;
        settings.save();
        return;
    end

    if (sub == 'watch') then
        cmd_watch(args);
        return;
    end

    if (sub == 'pull') then
        cmd_pull(args);
        return;
    end

    if (sub == 't' or sub == 'target' or sub == 'id') then
        local ti = target_index();
        if (ti == nil) then
            err('You have no target.');
            return;
        end
        if (sub == 'id') then
            local sid = AshitaCore:GetMemoryManager():GetEntity():GetServerId(ti);
            msg(('%s: ID %s (full ID %d)'):fmt(display_name(ti), hex(ti), sid or 0));
            return;
        end
        msg('Asking the server to track ' .. display_name(ti) .. '...');
        send_track(ti, false);
        return;
    end

    if (sub == 'search' or sub == 'find') then
        cmd_search(table.concat(args, ' ', 3));
        return;
    end

    if (sub == 'scan') then
        if (trackid.scan ~= nil) then
            warn('A scan is already running; try again in a moment.');
            return;
        end
        send_scan('list');
        return;
    end

    if (sub == 'debug') then
        trackid.debug = not trackid.debug;
        msg('Packet debug ' .. (trackid.debug and 'on' or 'off') .. '.');
        return;
    end

    if (sub == 'autotrack' or sub == 'sound' or sub == 'overlay') then
        local flag = on_off(args[3]);
        if (flag == nil) then
            err(('Usage: /trackid %s on | off'):fmt(sub));
            return;
        end
        trackid.settings[sub] = flag;
        settings.save();
        msg(('%s %s.'):fmt(sub, flag and 'on' or 'off'));
        return;
    end

    local index, alts = parse_id(args[2]);
    if (index == nil) then
        err('Not a valid ID: ' .. args[2] .. '. Try 0D3 (hex), #251 (the number the game shows) or 17219795 (full ID).');
        return;
    end
    local typed = args[2]:lower();
    if (typed:match('^#%d%d?%d?%d?$')) then
        msg(('%s matches hex ID %s here (full ID %d).'):fmt(args[2], hex(index), 0x01000000 + current_zone() * 0x1000 + index));
    elseif (typed:match('^#') or typed:match('^dec') or typed:match('^%d%d%d%d%d+$')) then
        msg(('%s is decimal; as a hex ID that is %s.'):fmt(args[2], hex(index)));
    end
    msg('Asking the server to track ' .. display_name(index) .. '...');
    send_track(index, false, alts);
end);

--[[ Packets ]]--

local function debug_packet(dir, e)
    if (trackid.debug and e.id >= 0x00F4 and e.id <= 0x00F6) then
        local n = math.min(e.size or #e.data, 24);
        local bytes = T{ };
        for i = 1, n do bytes:append(('%02X'):fmt(e.data:byte(i))); end
        print(chat.header(addon.name):append(chat.color1(6, ('%s 0x%03X%s: %s'):fmt(dir, e.id, e.injected and ' (addon)' or '', table.concat(bytes, ' ')))));
    end
end

ashita.events.register('packet_out', 'packet_out_cb', function (e)
    debug_packet('out', e);
    if (e.injected) then return; end

    if (e.id == 0x00F4) then
        -- The player opened Wide Scan; let them see the results even if our scan is in flight.
        trackid.user_scan_until = now() + 5;
    elseif (e.id == 0x00F6) then
        -- The player stopped tracking from the game menu.
        trackid.tracking = nil;
        trackid.pending = nil;
    end
end);

ashita.events.register('packet_in', 'packet_in_cb', function (e)
    if (e.id ~= 0x00F4) then debug_packet('in', e); end -- list entries are too many to print
    -- Zone change: forget everything that is zone specific.
    if (e.id == 0x000A) then
        trackid.tracking = nil;
        trackid.pending = nil;
        trackid.scan = nil;
        trackid.say_queue = T{ };
        trackid.present = T{ };
        trackid.last_seen = T{ };
        trackid.zone_hold = now() + 10;
        return;
    end

    local hide = trackid.scan ~= nil and now() > trackid.user_scan_until;

    -- Wide Scan list start / end
    if (e.id == 0x00F6) then
        local state = struct.unpack('B', e.data, 0x04 + 1);
        if (trackid.scan ~= nil and state == 0x02) then
            finish_scan();
        end
        if (hide and (state == 0x01 or state == 0x02)) then
            e.blocked = true;
        end
        return;
    end

    -- Wide Scan list entry
    if (e.id == 0x00F4) then
        if (trackid.scan ~= nil) then
            local index = struct.unpack('H', e.data, 0x04 + 1);
            local level = struct.unpack('B', e.data, 0x06 + 1);
            local dx    = struct.unpack('h', e.data, 0x08 + 1);
            local dz    = struct.unpack('h', e.data, 0x0A + 1);
            local ty    = bit.band(struct.unpack('B', e.data, 0x07 + 1), 0x07);
            trackid.scan.found[index] = T{ level = level, dx = dx, dz = dz, type = ty };
        end
        if (hide) then
            e.blocked = true;
        end
        return;
    end

    -- Tracking position update
    if (e.id == 0x00F5) then
        local x, y, z = struct.unpack('fff', e.data, 0x04 + 1);
        local index   = struct.unpack('H', e.data, 0x12 + 1);
        local state   = struct.unpack('B', e.data, 0x14 + 1);

        if (state == 2 or state == 3) then
            local name = display_name(index);
            trackid.tracking = nil;
            trackid.present[index] = nil;
            if (trackid.pending ~= nil and trackid.pending.index == index) then
                trackid.pending = nil;
            end
            warn('Lost track of ' .. name .. ' (it died or despawned).');
            play_alert();
            return;
        end

        local t = trackid.tracking;
        if (t == nil or t.index ~= index) then
            trackid.tracking = T{ index = index };
            t = trackid.tracking;
            if (trackid.pending ~= nil and trackid.pending.index == index) then
                ok('Now tracking ' .. display_name(index) .. '.');
            end
        end
        if (trackid.pending ~= nil and trackid.pending.index == index) then
            trackid.pending = nil;
        end
        t.x, t.y, t.z, t.last = x, y, z, now();
        return;
    end
end);

--[[ Timers and overlay ]]--

local function tick()
    local t = now();
    send_squad();

    -- Did the server accept our tracking request?
    local p = trackid.pending;
    if (p ~= nil and t > p.deadline) then
        trackid.pending = nil;
        if (not p.quiet) then
            warn(('The server did not start tracking %s. Checking Wide Scan to see why...'):fmt(display_name(p.index)));
            if (trackid.scan == nil) then
                send_scan('diagnose', p.index);
                trackid.scan.alts = p.alts;
            end
        end
    end

    -- Updates stop when tracking ends some other way.
    if (trackid.tracking ~= nil and trackid.tracking.last ~= nil and t - trackid.tracking.last > 15) then
        trackid.tracking = nil;
    end

    -- Scan timeout
    if (trackid.scan ~= nil and t - trackid.scan.started > 5) then
        trackid.scan = nil;
    end

    -- Background watch scan
    if (trackid.settings.watch_enabled and trackid.scan == nil and t >= trackid.next_scan and t >= trackid.zone_hold) then
        trackid.next_scan = t + math.max(2, trackid.settings.watch_interval);
        local party = AshitaCore:GetMemoryManager():GetParty();
        if (party:GetMemberIsActive(0) ~= 0 and party:GetMemberServerId(0) ~= 0 and #zone_watch() > 0) then
            send_scan();
        end
    end
end

local function draw_overlay()
    if (not trackid.settings.overlay) then return; end

    local watched = zone_watch();
    if (trackid.tracking == nil and #watched == 0) then return; end

    local flags = bit.bor(ImGuiWindowFlags_AlwaysAutoResize, ImGuiWindowFlags_NoFocusOnAppearing, ImGuiWindowFlags_NoNav);
    imgui.SetNextWindowBgAlpha(0.8);
    if (imgui.Begin('trackid', trackid.overlay_open, flags)) then
        local tr = trackid.tracking;
        if (tr ~= nil and tr.x ~= nil) then
            local mm = AshitaCore:GetMemoryManager();
            local me = mm:GetParty():GetMemberTargetIndex(0);
            local ent = mm:GetEntity();
            -- Ashita: X = east, Y = north, Z = height. Server packet: x = east, y = height, z = north.
            local dx = tr.x - ent:GetLocalPositionX(me);
            local dz = tr.z - ent:GetLocalPositionY(me);
            local dist = math.sqrt(dx * dx + dz * dz);
            imgui.TextColored({ 0.4, 1.0, 0.4, 1.0 }, 'Tracking ' .. display_name(tr.index));
            imgui.Text(('%.1f yalms %s'):fmt(dist, direction(dx, dz)));
        elseif (trackid.pending ~= nil) then
            imgui.Text('Requesting ' .. display_name(trackid.pending.index) .. '...');
        else
            imgui.TextDisabled('Not tracking');
        end

        if (#watched > 0) then
            imgui.Separator();
            imgui.TextDisabled(trackid.settings.watch_enabled and 'Watching' or 'Watch off');
            for _, w in ipairs(watched) do
                if (trackid.present[w.index]) then
                    imgui.TextColored({ 1.0, 0.85, 0.3, 1.0 }, display_name(w.index) .. ' - in range');
                else
                    imgui.TextDisabled(display_name(w.index));
                end
            end
        end
    end
    imgui.End();

    if (not trackid.overlay_open[1]) then
        trackid.overlay_open[1] = true;
        trackid.settings.overlay = false;
        settings.save();
        msg('Overlay hidden. Show it again with /trackid overlay on');
    end
end

--[[ The NM window (data\nms.lua, built from the server's own lists by tools\gen_nmdata.py) ]]--

local COLOR = {
    watched = { 1.0, 0.85, 0.3, 1.0 },
    partly  = { 1.0, 0.65, 0.4, 1.0 },
    plain   = { 1.0, 1.0, 1.0, 1.0 },
    dim     = { 0.65, 0.65, 0.65, 1.0 },
    button  = { 0.45, 0.33, 0.05, 1.0 }, -- the button of a watched NM
};
local GROUPS = { 'With a placeholder', 'Come back by themselves', 'Traded for or called' }; -- the rest folds away

local nmdata = { all = nil, zone = nil, rows = nil };

-- The rows of a zone: T{ name, level, group, how, ids = the NM's own indexes and then its placeholders', labels = by index, line, tip }
local function nm_rows(zone)
    if (nmdata.zone == zone) then return nmdata.rows; end
    if (nmdata.all == nil) then
        local f = loadfile(addon.path:append('\\data\\nms.lua'));
        local ok_, d = false, nil;
        if (f ~= nil) then ok_, d = pcall(f); end
        nmdata.all = (ok_ and type(d) == 'table') and d or false;
    end
    nmdata.zone, nmdata.rows = zone, nil;
    if (not nmdata.all) then return nil; end

    -- An ID both ways: the number the game shows (the last three digits of the full ID) and the hex index of the other commands.
    local function id_text(index)
        return ('#%03d (%s)'):fmt((0x01000000 + zone * 0x1000 + index) % 1000, hex(index));
    end
    local rows = T{ };
    for _, r in ipairs(nmdata.all[zone] or {}) do
        local row = T{ name = r[1], group = r[4], how = r[7], ids = T{ }, labels = T{ } };
        row.level = r[2] == 0 and '' or (r[2] == r[3] and ('Lv.%d'):fmt(r[2]) or ('Lv.%d-%d'):fmt(r[2], r[3]));
        local own = T{ };
        for _, idx in ipairs(r[5]) do
            row.ids:append(idx);
            row.labels[idx] = r[1];
            own:append(id_text(idx));
        end
        local names, by_name = T{ }, { };
        for i = 1, #r[6], 2 do
            local idx, name = r[6][i], r[6][i + 1];
            row.ids:append(idx);
            row.labels[idx] = name .. ' PH';
            if (by_name[name] == nil) then
                by_name[name] = T{ };
                names:append(name);
            end
            by_name[name]:append(id_text(idx));
        end
        -- Long lists are cut short in the row; the tooltip has them all.
        local function list(ids, most)
            if (#ids <= most) then return table.concat(ids, ', '); end
            return ('%s and %d more'):fmt(table.concat(ids, ', ', 1, most), #ids - most);
        end
        local short, long = T{ }, T{ };
        for _, name in ipairs(names) do
            short:append(name .. ' ' .. list(by_name[name], 4));
            long:append(name .. ' ' .. list(by_name[name], 120));
        end
        row.id_line = list(own, 3);
        row.line = #short > 0 and ('Placeholder: ' .. table.concat(short, ', ')) or r[7];
        row.tip = ('%s %s\n%s%s'):fmt(r[1], list(own, 120), #long > 0 and ('Placeholder: ' .. table.concat(long, ', ') .. '\n') or '', r[7]);
        rows:append(row);
    end
    nmdata.rows = rows;
    return rows;
end

-- How many of a row's IDs are watched. set: [index] = true for what is watched in this zone.
local function row_count(row, set)
    local n = 0;
    for _, idx in ipairs(row.ids) do
        if (set[idx]) then n = n + 1; end
    end
    return n;
end

-- Watches the NM and every placeholder. What is on the list already keeps its own label.
local function row_add(row, zone)
    for _, idx in ipairs(row.ids) do
        if (watch_entry(idx, zone) == nil) then
            trackid.settings.watch:append(T{ zone = zone, index = idx, label = row.labels[idx] });
        end
    end
    settings.save();
    trackid.next_scan = math.min(trackid.next_scan, now() + 1);
end

-- Takes exactly these IDs off the list of this zone.
local function row_remove(row, zone)
    for _, idx in ipairs(row.ids) do
        local _, i = watch_entry(idx, zone);
        while (i ~= nil) do
            table.remove(trackid.settings.watch, i);
            _, i = watch_entry(idx, zone);
        end
        trackid.present[idx] = nil;
        trackid.last_seen[idx] = nil;
    end
    settings.save();
end

-- Every text goes through TextUnformatted: the others read a percent sign as a format.
local function text(color, s)
    imgui.PushStyleColor(ImGuiCol_Text, color);
    imgui.TextUnformatted(s);
    imgui.PopStyleColor(1);
end

local function draw_row(row, key, set, zone)
    local n, all = row_count(row, set), #row.ids;
    local width = { imgui.GetFontSize() * 5, 0 };
    local add, remove = false, false;

    imgui.BeginGroup();
    if (n == all) then
        imgui.PushStyleColor(ImGuiCol_Button, COLOR.button);
        remove = imgui.Button('Remove##tid_a' .. key, width);
        imgui.PopStyleColor(1);
    else
        add = imgui.Button((n == 0 and 'Watch' or 'Add rest') .. '##tid_a' .. key, width);
        if (n > 0) then
            remove = imgui.Button('Remove##tid_r' .. key, width);
        end
    end
    imgui.EndGroup();

    imgui.SameLine();
    imgui.BeginGroup();
    imgui.PushTextWrapPos(0);
    local state = n == 0 and '' or (n == all and '  - watched' or ('  - %d of %d watched'):fmt(n, all));
    text(n == 0 and COLOR.plain or (n == all and COLOR.watched or COLOR.partly), ('%s  %s  %s%s'):fmt(row.name, row.level, row.id_line, state));
    text(COLOR.dim, row.line);
    imgui.PopTextWrapPos();
    imgui.EndGroup();
    if (imgui.IsItemHovered()) then
        imgui.BeginTooltip();
        imgui.PushTextWrapPos(imgui.GetFontSize() * 30);
        imgui.TextUnformatted(row.tip);
        imgui.PopTextWrapPos();
        imgui.EndTooltip();
    end

    if (add) then row_add(row, zone); end
    if (remove) then row_remove(row, zone); end
end

local function draw_window()
    if (not trackid.settings.window) then return; end
    local zone = current_zone();
    if (zone == nil or zone == 0) then return; end

    local rows = nm_rows(zone);
    local flags = bit.bor(ImGuiWindowFlags_NoFocusOnAppearing, ImGuiWindowFlags_NoNav);
    imgui.SetNextWindowSize({ 380, 320 }, ImGuiCond_FirstUseEver);
    imgui.SetNextWindowBgAlpha(0.85);
    if (imgui.Begin('NMs of ' .. zone_name(zone) .. '###trackid_nms', trackid.window_open, flags)) then
        if (not trackid.settings.watch_enabled) then
            text(COLOR.partly, 'The watch scan is off.');
            imgui.SameLine();
            if (imgui.Button('Turn on##tid_scan')) then
                trackid.settings.watch_enabled = true;
                trackid.next_scan = 0;
                settings.save();
            end
        end

        if (rows == nil) then
            text(COLOR.dim, 'data\\nms.lua is missing.');
        elseif (#rows == 0) then
            text(COLOR.dim, 'No NMs are known in this zone.');
        else
            local set = { };
            for _, w in ipairs(zone_watch()) do set[w.index] = true; end
            local shown, others, watched = nil, 0, 0;
            for i, row in ipairs(rows) do
                if (row.group <= #GROUPS) then
                    if (shown ~= row.group) then
                        shown = row.group;
                        text(COLOR.dim, GROUPS[shown]);
                        imgui.Separator();
                    end
                    draw_row(row, i, set, zone);
                else
                    others = others + 1;
                    if (row_count(row, set) > 0) then watched = watched + 1; end
                end
            end
            if (others > 0) then
                local label = ('Quests, battlefields and events: %d%s###tid_others%d'):fmt(others, watched > 0 and (', %d watched'):fmt(watched) or '', zone);
                if (imgui.CollapsingHeader(label)) then
                    for i, row in ipairs(rows) do
                        if (row.group > #GROUPS) then draw_row(row, i, set, zone); end
                    end
                end
            end
        end
    end
    imgui.End();

    if (not trackid.window_open[1]) then
        trackid.window_open[1] = true;
        trackid.settings.window = false;
        settings.save();
    end
end

ashita.events.register('d3d_present', 'present_cb', function ()
    tick();
    draw_overlay();
    draw_window();
end);

ashita.events.register('load', 'load_cb', function ()
    msg('Loaded. Type /trackid help for commands.');
end);

ashita.events.register('unload', 'unload_cb', function ()
    settings.save();
end);
