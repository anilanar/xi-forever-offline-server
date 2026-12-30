--[[
* usegear - use a piece of gear you wear or carry, also when it lies in a wardrobe (XI: Forever Offline, Ashita v4).
*
* The game client offers "Use" only for gear in the bag. The server takes the use from every wardrobe, as long as the
* piece is worn. So this sends the same item-use packet (0x037) the client sends, with the wardrobe in it.
* A piece that is only carried is put on first (0x050, the client's own equip packet), used after its equip delay, and then
* the old gear is put back from the bag and slot it came from. The server still checks everything itself.
* What was worn is written to config/addons/usegear until it is back, so an unload or a crash does not lose it.
*
* Usage:
*   /usegear <part of the name>   use that piece on yourself
*   /usegear stop                 end it and put the old gear back
*   /usegear                      list the worn pieces that have a use, with charges and wait, and the carried ones that are ready
--]]

addon.name    = 'usegear';
addon.author  = 'Claude for Anil';
addon.version = '2.0';
addon.desc    = 'Use a piece of gear you wear or carry, also from a wardrobe.';
addon.link    = '';

require 'common';

local chat = require 'chat';

local EPOCH       = 1009810800; -- the server counts item times in seconds from here
local ANSWER_WAIT = 3;          -- seconds the server gets to answer
local ITEM_START  = 9;          -- "starts to use an item" in the action packet
local ITEM_FINISH = 5;          -- "has used an item"
local INTERRUPTED = 0x74697073; -- the action number of a start that is really an interruption ("spit")
local ON_SELF     = 1;          -- target flag

local EQUIP_EVERY = 1.5;        -- seconds between two tries to put the piece on
local EQUIP_WAIT  = 5;          -- seconds the server gets to put it on
local USE_LONGEST = 30;         -- seconds a use may take (the longest in the game: 16, and 8 to finish)
local BACK_EVERY  = 2;          -- seconds between two tries to put the old gear back
local BACK_TRIES  = 15;         -- tries, counted only while gear can be changed
local ZONE_REST   = 5;          -- seconds after a zone change before gear is touched

local ENGAGED, CUTSCENE, CRAFTING = 1, 4, 44; -- what the player is doing (animation.yaml of the server)
local DEAD    = { [2] = true, [3] = true };
local FISHING = { [6] = true, [38] = true, [39] = true, [40] = true, [41] = true, [42] = true, [43] = true, [50] = true, [51] = true,
    [52] = true, [53] = true, [56] = true, [57] = true, [58] = true, [59] = true, [60] = true, [61] = true, [62] = true };

local RANGED, AMMO = 2, 3;
local SLOTS = { [0] = 'main hand', 'sub', 'ranged', 'ammo', 'head', 'body', 'hands', 'legs', 'feet', 'neck', 'waist', 'ear 1', 'ear 2',
    'ring 1', 'ring 2', 'back' };

-- Words for the kind of a piece, with the slots they mean: "emperor ring" finds the Emperor Band.
local KINDS = { ring = 0x6000, band = 0x6000, earring = 0x1800, belt = 0x400, cape = 0x8000, mantle = 0x8000 };

-- Pieces whose effect the server ends the moment they come off (onItemUnequip in scripts/items), with its length in seconds.
-- They stay on that long. The test compares this list with the scripts.
local WHILE_WORN = {
    [12406] = 180, [14515] = 60, [14516] = 180, [14517] = 60, [14677] = 180, [14678] = 300, [14679] = 180, [14680] = 180,
    [14681] = 600, [14785] = 180, [14786] = 180, [14787] = 180, [14788] = 180, [14789] = 180, [14925] = 180, [15261] = 180,
    [15290] = 180, [15526] = 120, [15552] = 1200, [15553] = 1200, [15555] = 1200, [15556] = 1200, [15596] = 180,
    [15681] = 180, [18231] = 1800, [18239] = 180, [18240] = 180, [18241] = 60, [18242] = 60, [18243] = 180, [18692] = 3600,
    [18693] = 3600, [18694] = 3600,
};

local BAGS = {
    { 0, 'your bag' }, { 8, 'Wardrobe 1' }, { 10, 'Wardrobe 2' }, { 11, 'Wardrobe 3' }, { 12, 'Wardrobe 4' },
    { 13, 'Wardrobe 5' }, { 14, 'Wardrobe 6' }, { 15, 'Wardrobe 7' }, { 16, 'Wardrobe 8' },
};

-- Pieces that give an exp or capacity bonus: the server refuses them while a bonus of that kind is still on (onItemCheck in
-- scripts/items). By the buff that is in the way. The test compares this list with the scripts.
local BONUS = {
    [249] = { 10796, 11666, 14671, 15198, 15761, 15762, 15763, 15793, 15840, 26164, 27556, 28528, 28562, 28568, 28569,
        23867, 25725 }, -- (the last two: Forever Patch and Forever Beta Shirt, modules/custom/lua)
    [579] = { 15199, 26165, 27557, 28469, 28546, 28563 },
};

local in_mog_house = false; -- from the zone-in packet, so known from the first zone change after loading
local waiting      = nil;   -- { name, player, till }: a use the server has not answered yet
local job          = nil;   -- a carried piece on its way: see start_job
local settled_at   = 0;     -- os.clock() from which gear may be touched after a zone change
local looked_for   = nil;   -- the character whose note was looked for

-- The game's chat takes a percent sign as a format mark, so none may get through.
local function say(text, bad)
    text = text:gsub('%%', '');
    print(chat.header(addon.name) .. (bad and chat.error(text) or chat.message(text)));
end

local time_ok, game_time = pcall(require, 'ffxi.time');

local function now()
    if time_ok and type(game_time) == 'table' then
        local ok, t = pcall(game_time.get_unix_timestamp);
        t = ok and tonumber(t) or 0;
        if t > EPOCH then return t; end
    end
    return os.time();
end

local function u32(s, i)
    local a, b, c, d = s:byte(i, i + 3);
    return a + b * 0x100 + c * 0x10000 + d * 0x1000000;
end

-- One gear item with its name, charges and seconds to wait; nil when the slot is empty or holds no gear.
local function read_gear(inv, bag, slot, worn)
    local item = inv:GetContainerItem(bag, slot);
    if item == nil or item.Id == nil or item.Id == 0 or item.Id == 65535 then return nil; end
    local res = AshitaCore:GetResourceManager():GetItemById(item.Id);
    if res == nil or (res.Type ~= 4 and res.Type ~= 5) then return nil; end

    local gear = { id = item.Id, res = res, extra = item.Extra, price = item.Price or 0,
        name = res.Name[1] or '?', bag = bag, slot = slot, max = res.MaxCharges or 0, targets = res.Targets or 0 };
    local ok, long = pcall(function () return res.LogNameSingular[1]; end);
    gear.long = ok and long or gear.name;

    local extra = item.Extra;
    -- 1 in front: the server's mark of a piece with a use
    gear.usable = type(extra) == 'string' and #extra >= 12 and extra:byte(1) == 1;
    if gear.usable then
        gear.charges = extra:byte(2);
        gear.wait    = 0;
        -- 0x40: the server called it ready. Else: when its reuse time ends, and when its equip delay ends.
        if bit.band(extra:byte(4), 0x40) == 0 then
            -- (an equip delay counts only for a worn piece: putting it on starts it anew)
            gear.wait = math.max(0, math.max(u32(extra, 5), worn and u32(extra, 9) or 0) + EPOCH - now());
        end
    end
    return gear;
end

local function worn_gear(inv)
    local list = {};
    for equip = 0, 15 do
        local e = inv:GetEquippedItem(equip);
        if e ~= nil and e.Index ~= nil and e.Index ~= 0 then
            local gear = read_gear(inv, math.floor(e.Index / 256) % 256, e.Index % 256, true);
            if gear ~= nil then list[#list + 1] = gear; end
        end
    end
    return list;
end

-- What is worn in one slot, as bag * 256 + slot in the bag; 0 for nothing.
local function worn_index(inv, equip)
    local e = inv:GetEquippedItem(equip);
    return e ~= nil and e.Index or 0;
end

local function index_of(gear) return gear.bag * 256 + gear.slot; end

-- The pieces with a use that are carried and not worn.
local function carried_gear(inv)
    local worn, list = {}, {};
    for equip = 0, 15 do worn[worn_index(inv, equip)] = true; end
    for _, bag in ipairs(BAGS) do
        for slot = 1, inv:GetContainerCountMax(bag[1]) do
            if not worn[bag[1] * 256 + slot] then
                local gear = read_gear(inv, bag[1], slot);
                if gear ~= nil and gear.usable then
                    gear.place      = bag[2];
                    list[#list + 1] = gear;
                end
            end
        end
    end
    return list;
end

-- The pieces whose name holds the text. A full name beats a part of a name; the second result says which it was.
local function matching(list, text)
    local full, part = {}, {};
    for _, gear in ipairs(list) do
        local name, long = gear.name:lower(), gear.long:lower();
        if name == text or long == text then
            full[#full + 1] = gear;
        elseif name:find(text, 1, true) or long:find(text, 1, true) then
            part[#part + 1] = gear;
        end
    end
    return #full > 0 and full or part, #full > 0;
end

-- For a text that is part of no name: each word is in the name or tells the kind, and at least one is in the name.
local function matching_words(list, text)
    local out = {};
    for _, gear in ipairs(list) do
        local name, all, any = gear.name:lower() .. ' ' .. gear.long:lower(), true, false;
        for word in text:gmatch('%S+') do
            if name:find(word, 1, true) then
                any = true;
            elseif bit.band(gear.res.Slots or 0, KINDS[word] or 0) == 0 then
                all = false;
            end
        end
        if all and any then out[#out + 1] = gear; end
    end
    return out;
end

local function names(list)
    local seen, out = {}, {};
    for _, gear in ipairs(list) do
        if not seen[gear.name] then
            seen[gear.name] = true;
            out[#out + 1]   = gear.name;
        end
    end
    return out;
end

local function seconds(n)
    local text = n == 1 and '1 second' or (n .. ' seconds');
    if n >= 3600 then return ('%s (%d h %d min)'):format(text, math.floor(n / 3600), math.floor(n / 60) % 60); end
    if n >= 60 then return ('%s (%d min %d s)'):format(text, math.floor(n / 60), n % 60); end
    return text;
end

local function on_self(gear) return gear.targets == 0 or bit.band(gear.targets, ON_SELF) ~= 0; end

-- Whether a bonus that is on now keeps the server from taking this piece.
local function bonus_in_the_way(gear)
    local buffs = AshitaCore:GetMemoryManager():GetPlayer():GetBuffs();
    if buffs == nil then return false; end
    for i = 0, 32 do
        for _, id in ipairs(BONUS[buffs[i]] or {}) do
            if id == gear.id then return true; end
        end
    end
    return false;
end

-- One line on why the player cannot wear the piece, or nil. The server asks the same (charutils EquipArmor), with the level
-- after level sync.
local function cannot_wear(gear)
    local mem    = AshitaCore:GetMemoryManager();
    local player = mem:GetPlayer();
    local level  = player:GetMainJobLevel();
    local race   = mem:GetEntity():GetRace(mem:GetParty():GetMemberTargetIndex(0));
    if bit.band(gear.res.Jobs or -1, bit.lshift(1, player:GetMainJob())) == 0 then
        return ('Your job cannot wear %s.'):format(gear.name);
    elseif (gear.res.Level or 0) > level then
        return ('%s needs level %d and you are level %d%s.'):format(gear.name, gear.res.Level, level,
            player:GetJobLevel(player:GetMainJob()) > level and ' (level sync)' or '');
    elseif race ~= nil and race > 0 and bit.band(gear.res.Races or -1, bit.lshift(1, race)) == 0 then
        return ('Your race cannot wear %s.'):format(gear.name);
    end
end

local function show_list(inv)
    local count = 0;
    -- A piece made with one charge (Warp Ring) never runs out, so a 1 there says nothing. The most it can hold is
    -- not shown: the client's number is not always the server's (Chariot Band: 3 and 7).
    local function charges(gear)
        if gear.charges > 1 then return ', ' .. gear.charges .. ' charges'; end
        return gear.charges == 1 and gear.max > 1 and ', 1 charge' or '';
    end
    for _, gear in ipairs(worn_gear(inv)) do
        if gear.usable then
            count = count + 1;
            local state = 'ready';
            if gear.charges == 0 then
                state = 'no charge left';
            elseif gear.wait > 0 then
                state = seconds(gear.wait) .. ' left';
            elseif bonus_in_the_way(gear) then
                state = 'not while another bonus is on';
            end
            say(gear.name .. ': ' .. state .. charges(gear));
        end
    end
    for _, gear in ipairs(carried_gear(inv)) do
        if gear.charges > 0 and gear.wait == 0 and on_self(gear) and cannot_wear(gear) == nil
            and not bonus_in_the_way(gear) then
            count = count + 1;
            say(('%s: ready%s (not worn, in %s)'):format(gear.name, charges(gear), gear.place));
        end
    end
    if count == 0 then say('You wear and carry no gear that can be used now.'); end
end

local function player_id()
    local party = AshitaCore:GetMemoryManager():GetParty();
    local id, index = party:GetMemberServerId(0), party:GetMemberTargetIndex(0);
    if id == 0 or index == 0 then return nil; end
    return id, index;
end

-- header (id, length in words times 2, sync), UniqueNo, ItemNum, ActIndex, PropertyItemIndex, padding, Category
local function send_use(gear)
    local id, index = player_id();
    if id == nil then
        say('Not now: you are changing zones.', true);
        return false;
    end

    AshitaCore:GetPacketManager():AddOutgoingPacket(0x37, {
        0x37, 0x0A, 0x00, 0x00,
        id % 256, math.floor(id / 0x100) % 256, math.floor(id / 0x10000) % 256, math.floor(id / 0x1000000) % 256,
        0x00, 0x00, 0x00, 0x00,
        index % 256, math.floor(index / 256) % 256, gear.slot, 0x00,
        gear.bag, 0x00, 0x00, 0x00,
    });
    waiting = { name = gear.name, player = id, till = os.clock() + ANSWER_WAIT };
    say('Using ' .. gear.name .. '. Stand still until it is done.');
    return true;
end

-- header, PropertyItemIndex, EquipKind, Category, padding. Slot 0 of the bag takes the piece off.
local function send_equip(equip, index)
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x50, {
        0x50, 0x04, 0x00, 0x00,
        index % 256, equip, math.floor(index / 256), 0x00,
    });
end

-----------------------------------
-- A carried piece: on, wait, use, old gear back
-----------------------------------
local function note_path(player)
    return ('%s/config/addons/usegear/worn_%d.txt'):format(AshitaCore:GetInstallPath(), player);
end

-- The note on disk: the character, the piece, and for each slot what was worn (bag * 256 + slot, item id).
local function write_note()
    pcall(ashita.fs.create_directory, AshitaCore:GetInstallPath() .. '/config/addons/usegear');
    local f = io.open(note_path(job.player), 'w');
    if f == nil then
        say('Could not write down your old gear. It still comes back, but not after a crash.', true);
        return;
    end
    f:write(('piece %d %d %d\n'):format(job.index, job.equip, job.id));
    for equip = 0, 15 do f:write(('%d %d %d\n'):format(equip, job.old[equip].index, job.old[equip].id)); end
    f:close();
end

local function read_note(player)
    local f = io.open(note_path(player), 'r');
    if f == nil then return nil; end
    local text = f:read('*a') or '';
    f:close();

    local index, equip, id = text:match('piece (%d+) (%d+) (%d+)');
    if index == nil then return nil; end
    local found = { player = player, index = tonumber(index), equip = tonumber(equip), id = tonumber(id), old = {}, name = 'the piece' };
    for e = 0, 15 do found.old[e] = { index = 0, id = 0 }; end
    for e, i, n in text:gmatch('\n(%d+) (%d+) (%d+)') do
        found.old[tonumber(e)] = { index = tonumber(i), id = tonumber(n) };
    end
    return found;
end

local function end_job()
    os.remove(note_path(job.player));
    job = nil;
end

local function item_id(inv, index)
    local item = inv:GetContainerItem(math.floor(index / 256), index % 256);
    return item ~= nil and item.Id or 0;
end

-- What still has to go back: { equip, index, there }. Only slots that hold the piece or nothing: whatever else is in a slot
-- was put there by the player or a gear set in the meantime, and stays.
local function still_missing(inv)
    local worn, list = {}, {};
    for equip = 0, 15 do worn[worn_index(inv, equip)] = true; end
    for equip = 0, 15 do
        local old, is = job.old[equip], worn_index(inv, equip);
        if is ~= old.index and (is == job.index or is == 0) then
            if old.index == 0 or worn[old.index] then
                if is == job.index then list[#list + 1] = { equip = equip, index = 0, there = true }; end
            else
                list[#list + 1] = { equip = equip, index = old.index, id = old.id, there = item_id(inv, old.index) == old.id };
            end
        end
    end
    return list;
end

local function put_back()
    job.phase, job.tries, job.next_try = 'back', 0, 0;
end

local function status_now(index) return AshitaCore:GetMemoryManager():GetEntity():GetStatus(index); end

-- Whether the server takes an equip packet now, as far as the client knows.
local function can_change()
    local id, index = player_id();
    if id == nil or id ~= job.player or os.clock() < settled_at then return false; end
    local zoning = AshitaCore:GetMemoryManager():GetPlayer():GetIsZoning();
    if zoning ~= 0 and zoning ~= false then return false; end
    local status = status_now(index);
    return status ~= CUTSCENE and not FISHING[status];
end

local function step_back(inv, t)
    if not can_change() or t < job.next_try then return; end
    local missing = still_missing(inv);
    if #missing == 0 then
        -- a try to put the piece on may still be under way
        if t < job.sent_at + BACK_EVERY then return; end
        if job.moved then say('Your old gear is back on.'); end
        end_job();
        return;
    end

    job.tries = job.tries + 1;
    if job.tries > BACK_TRIES then
        local list = {};
        for _, m in ipairs(missing) do
            local res = m.id and AshitaCore:GetResourceManager():GetItemById(m.id);
            list[#list + 1] = SLOTS[m.equip] .. (res and ' (' .. res.Name[1] .. ')' or '');
        end
        say(('Could not put your old gear back: %s. Do it yourself, or /usegear stop to try again.'):format(table.concat(list, ', ')), true);
        job.phase = 'failed';
        return;
    end
    for _, m in ipairs(missing) do
        if m.there then
            send_equip(m.equip, m.index);
            job.moved   = true;
            job.sent_at = t;
        end
    end
    job.next_try = t + BACK_EVERY;
end

local function weapon_in_fight()
    local _, index = player_id();
    return job.weapon and index ~= nil and status_now(index) == ENGAGED;
end

local function step_on(inv, t)
    if worn_index(inv, job.equip) == job.index then
        -- the server sends the piece anew with the end of its equip delay
        job.worn_at = job.worn_at or t;
        local gear  = read_gear(inv, job.gear.bag, job.gear.slot, true);
        local fresh = gear ~= nil and gear.extra ~= job.gear.extra;
        if fresh or t >= job.worn_at + EQUIP_EVERY then
            local wait = math.ceil(fresh and gear.wait or job.gear.res.CastDelay or 0) + 2; -- (two: both clocks count whole seconds)
            job.phase, job.use_at = 'wait', t + wait;
            say(('Ready in %s. Stand still then. /usegear stop ends it.'):format(seconds(wait)));
        end
    elseif t >= job.till then
        say(('The server did not let you put on %s. Something may lock that slot now.'):format(job.name), true);
        put_back();
    elseif t >= job.next_try and can_change() then
        send_equip(job.equip, job.index);
        job.next_try, job.sent_at = t + EQUIP_EVERY, t;
    end
end

local function step_wait(inv, t)
    if worn_index(inv, job.equip) ~= job.index then
        say(('%s is not used: something else changed your gear (you, a gear set or the app).'):format(job.name), true);
        put_back();
    elseif weapon_in_fight() then
        say(('A fight started: %s is not used, your weapon comes back.'):format(job.name), true);
        put_back();
    elseif t >= job.use_at then
        local _, index = player_id();
        local status   = index and status_now(index);
        if index == nil or status == CUTSCENE or DEAD[status] then
            say(('%s is not used: you are in a cutscene or knocked out.'):format(job.name), true);
            put_back();
        elseif send_use(job.gear) then
            job.phase, job.till = 'use', t + ANSWER_WAIT + 1;
        else
            put_back();
        end
    end
end

local function used()
    local stay = WHILE_WORN[job.id];
    if stay == nil then
        put_back();
        return;
    end
    job.phase, job.till = 'stay', os.clock() + stay;
    say(('%s works only while you wear it, so it stays on for %s. /usegear stop puts your old gear back now.'):format(job.name, seconds(stay)));
end

local function step_job()
    local inv, t = AshitaCore:GetMemoryManager():GetInventory(), os.clock();
    if job.phase == 'on' then
        step_on(inv, t);
    elseif job.phase == 'wait' then
        step_wait(inv, t);
    elseif job.phase == 'use' and t >= job.till then
        put_back();
    elseif job.phase == 'stay' and t >= job.till and not weapon_in_fight() then
        put_back();
    end
    if job.phase == 'back' then step_back(inv, t); end
end

-- The slot for the piece: an empty one of two, else the first it goes in.
local function slot_for(inv, gear)
    local first;
    for equip = 0, 15 do
        if bit.band(gear.res.Slots or 0, bit.lshift(1, equip)) ~= 0 then
            first = first or equip;
            if equip >= 11 and worn_index(inv, equip) == 0 then return equip; end
        end
    end
    return first;
end

local function start_job(inv, gear)
    local id, index = player_id();
    local player    = AshitaCore:GetMemoryManager():GetPlayer();
    local zoning    = player:GetIsZoning();
    if id == nil or (zoning ~= 0 and zoning ~= false) or os.clock() < settled_at then
        say('Not now: you are changing zones. Try again in a moment.', true);
        return;
    end

    local status = status_now(index);
    local equip  = slot_for(inv, gear);
    local weapon = equip ~= nil and (equip <= RANGED or (equip == AMMO and worn_index(inv, RANGED) ~= 0));
    local why    = cannot_wear(gear);
    if equip == nil then
        why = gear.name .. ' goes in no slot.';
    elseif gear.price > 0 then
        why = gear.name .. ' is for sale in your bazaar.';
    elseif status == CUTSCENE then
        why = 'Not in a cutscene.';
    elseif DEAD[status] then
        why = 'Not while you are knocked out.';
    elseif status == CRAFTING then
        why = 'Not while you craft.';
    elseif FISHING[status] then
        why = 'Not while you fish.';
    elseif why == nil and weapon and status == ENGAGED then
        why = ('Not in a fight: %s would take your weapon off and you would lose your TP.'):format(gear.name);
    end
    if why ~= nil then
        say(why, true);
        return;
    end

    local old = {};
    for e = 0, 15 do
        local i = worn_index(inv, e);
        old[e] = { index = i, id = i ~= 0 and item_id(inv, i) or 0 };
    end
    job = { phase = 'on', player = id, id = gear.id, name = gear.name, gear = gear, index = index_of(gear), equip = equip,
        weapon = weapon, old = old, till = os.clock() + EQUIP_WAIT, next_try = 0, sent_at = 0 };
    write_note();

    local tp = weapon and AshitaCore:GetMemoryManager():GetParty():GetMemberTP(0) or 0;
    say(('Putting on %s from %s.%s'):format(gear.name, gear.place, tp > 0 and ' Your TP goes to 0.' or ''));
    step_job();
end

local function stop()
    if job == nil then
        say('Nothing to stop.');
    elseif job.phase == 'use' then
        say(job.name .. ' is being used right now. Your old gear comes back right after.');
    else
        say('Stopped ' .. job.name .. '. Your old gear comes back.');
        put_back();
    end
end

-- One line on why the piece cannot be used now, or nil.
local function not_now(gear)
    if not on_self(gear) then
        return gear.name .. ' cannot be used on yourself, and /usegear does only that.';
    elseif gear.charges == 0 then
        return gear.name .. ' has no charge left.';
    elseif gear.wait > 0 then
        return gear.name .. ' is not ready: ' .. seconds(gear.wait) .. ' left.';
    elseif in_mog_house then
        return 'Not in the Mog House: go outside to use ' .. gear.name .. '.';
    elseif bonus_in_the_way(gear) then
        return ('Not now: you still have an exp or capacity bonus. %s works again when it is used up or over.'):format(gear.name);
    end
end

local function use(inv, text)
    if job ~= nil and job.phase ~= 'stay' and job.phase ~= 'failed' then
        say(('Still busy with %s. /usegear stop ends it.'):format(job.name), true);
        return;
    end

    -- Worn pieces first. Only the full name of a carried piece beats a part of the name of a worn one.
    local found, full   = matching(worn_gear(inv), text);
    local other, exact  = matching(carried_gear(inv), text);
    if #found == 0 and #other == 0 then
        found, other = matching_words(worn_gear(inv), text), matching_words(carried_gear(inv), text);
    end
    local usable        = {};
    for _, gear in ipairs(found) do
        if gear.usable then usable[#usable + 1] = gear; end
    end
    local carried = #other > 0 and (#usable == 0 or (exact and not full));
    if carried then usable = other; end
    if #usable == 0 then
        if #found > 0 then
            say(found[1].name .. ' has no use.', true);
        else
            say(('You wear and carry no gear with a use that fits "%s". /usegear lists what you can use.'):format(text), true);
        end
        return;
    end

    local different = names(usable);
    if #different > 1 then
        say(('"%s" fits %s. Type more of the name.'):format(text, table.concat(different, ' and ')), true);
        return;
    end

    -- the same piece twice: one with a charge first, then the shorter wait
    table.sort(usable, function (a, b)
        if (a.charges > 0) ~= (b.charges > 0) then return a.charges > 0; end
        return a.wait < b.wait;
    end);

    local gear = usable[1];
    local why  = not_now(gear);
    if why ~= nil then
        say(why, true);
    elseif not carried then
        send_use(gear);
    elseif job ~= nil and job.phase == 'stay' then
        say(('%s is still on for its effect. /usegear stop puts your old gear back first.'):format(job.name), true);
    else
        start_job(inv, gear);
    end
end

ashita.events.register('command', 'usegear_command', function (e)
    local word, rest = e.command:match('^(%S+)%s*(.-)%s*$');
    if word == nil or word:lower() ~= '/usegear' then return; end
    e.blocked = true;

    local inv  = AshitaCore:GetMemoryManager():GetInventory();
    local text = rest:gsub('"', ''):lower();
    if text == '' then
        show_list(inv);
    elseif text == 'stop' then
        stop();
    else
        use(inv, text);
    end
end);

ashita.events.register('packet_in', 'usegear_packet_in', function (e)
    if e.id == 0x00A then
        waiting    = nil;
        settled_at = os.clock() + ZONE_REST;
        if #e.data > 0x80 then in_mog_house = e.data:byte(0x81) == 1 or e.data:byte(0x81) == 5; end
        if job ~= nil and (job.phase == 'on' or job.phase == 'wait') then
            say(('%s is not used: you changed zones first.'):format(job.name), true);
            put_back();
        elseif job ~= nil and job.phase == 'use' then
            put_back();
        end
    elseif (waiting ~= nil or job ~= nil) and e.id == 0x028 and #e.data >= 15 then
        -- the player's own action: caster (32 bits) from byte 5, then 6 + 4 bits, then its kind (4 bits) and number (32 bits)
        local caster, kind = u32(e.data, 6), math.floor(e.data:byte(11) / 4) % 16;
        if waiting ~= nil and caster == waiting.player and kind == ITEM_START then waiting = nil; end
        if job ~= nil and job.phase == 'use' and caster == job.player then
            local number = math.floor(e.data:byte(11) / 64) + (u32(e.data, 12) % 0x40000000) * 4;
            if kind == ITEM_FINISH then
                used();
            elseif kind == ITEM_START and number == INTERRUPTED then
                say(('%s was interrupted and is not used.'):format(job.name), true);
                put_back();
            elseif kind == ITEM_START then
                job.till = os.clock() + USE_LONGEST;
            end
        end
    elseif waiting ~= nil and e.id == 0x029 and #e.data >= 8 then
        -- the game shows this line itself ("You cannot use that item.")
        if u32(e.data, 5) == waiting.player then
            waiting = nil;
            -- other lines come this way too, so a start may still follow
            if job ~= nil and job.phase == 'use' then job.till = os.clock() + 1; end
        end
    end
end);

ashita.events.register('d3d_present', 'usegear_present', function ()
    if waiting ~= nil and os.clock() > waiting.till then
        local name = waiting.name;
        waiting = nil;
        say('The server did not start ' .. name .. '. It does not in the Mog House, in a cutscene or while you do something else.', true);
    end

    -- once per character: a note left by an unload or a crash
    local id = player_id();
    if id ~= nil and id ~= looked_for then
        looked_for = id;
        if job ~= nil and job.player ~= id then job = nil; end
        if job == nil then
            job = read_note(id);
            if job ~= nil then
                job.sent_at = 0;
                put_back();
            end
        end
    end
    if job ~= nil then step_job(); end
end);

ashita.events.register('unload', 'usegear_unload', function ()
    if job == nil or job.phase == 'failed' then return; end
    -- nobody is left to look whether it worked, so the note stays for the next load
    if can_change() then
        for _, m in ipairs(still_missing(AshitaCore:GetMemoryManager():GetInventory())) do
            if m.there then send_equip(m.equip, m.index); end
        end
        say('Unloaded while your gear was changed: your old gear goes back now. The next load checks it.');
    else
        say('Unloaded while your gear was changed. Load usegear again and it puts your old gear back.', true);
    end
end);
