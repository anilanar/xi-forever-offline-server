--[[
* usegear - use a piece of gear you wear, also when it lies in a wardrobe (XI: Forever Offline, Ashita v4).
*
* The game client offers "Use" only for gear in the bag. The server takes the use from every wardrobe, as long as the
* piece is worn. So this sends the same item-use packet (0x037) the client sends, with the wardrobe in it.
* It never puts gear on or takes it off. The server still checks everything itself.
*
* Usage:
*   /usegear <part of the name>   use that worn piece on yourself
*   /usegear                      list the worn pieces that have a use, with charges and wait
--]]

addon.name    = 'usegear';
addon.author  = 'Claude for Anil';
addon.version = '1.0';
addon.desc    = 'Use a worn piece of gear, also from a wardrobe.';
addon.link    = '';

require 'common';

local chat = require 'chat';

local EPOCH       = 1009810800; -- the server counts item times in seconds from here
local ANSWER_WAIT = 3;          -- seconds the server gets to answer
local ITEM_START  = 9;          -- "starts to use an item" in the action packet
local ON_SELF     = 1;          -- target flag

local BAGS = {
    { 0, 'your bag' }, { 8, 'Wardrobe 1' }, { 10, 'Wardrobe 2' }, { 11, 'Wardrobe 3' }, { 12, 'Wardrobe 4' },
    { 13, 'Wardrobe 5' }, { 14, 'Wardrobe 6' }, { 15, 'Wardrobe 7' }, { 16, 'Wardrobe 8' },
};

local in_mog_house = false; -- from the zone-in packet, so known from the first zone change after loading
local waiting      = nil;   -- { name, player, till }: a use the server has not answered yet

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
local function read_gear(inv, bag, slot)
    local item = inv:GetContainerItem(bag, slot);
    if item == nil or item.Id == nil or item.Id == 0 or item.Id == 65535 then return nil; end
    local res = AshitaCore:GetResourceManager():GetItemById(item.Id);
    if res == nil or (res.Type ~= 4 and res.Type ~= 5) then return nil; end

    local gear = { name = res.Name[1] or '?', bag = bag, slot = slot, max = res.MaxCharges or 0, targets = res.Targets or 0 };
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
            gear.wait = math.max(0, math.max(u32(extra, 5), u32(extra, 9)) + EPOCH - now());
        end
    end
    return gear;
end

local function worn_gear(inv)
    local list = {};
    for equip = 0, 15 do
        local e = inv:GetEquippedItem(equip);
        if e ~= nil and e.Index ~= nil and e.Index ~= 0 then
            local gear = read_gear(inv, math.floor(e.Index / 256) % 256, e.Index % 256);
            if gear ~= nil then list[#list + 1] = gear; end
        end
    end
    return list;
end

-- The pieces whose name holds the text. A full name beats a part of a name.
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
    return #full > 0 and full or part;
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

local function show_list(inv)
    local count = 0;
    for _, gear in ipairs(worn_gear(inv)) do
        if gear.usable then
            count = count + 1;
            local state = 'ready';
            if gear.charges == 0 then
                state = 'no charge left';
            elseif gear.wait > 0 then
                state = seconds(gear.wait) .. ' left';
            end
            -- A piece made with one charge (Warp Ring) never runs out, so a 1 there says nothing. The most it can hold is
            -- not shown: the client's number is not always the server's (Chariot Band: 3 and 7).
            local charges = '';
            if gear.charges > 1 then
                charges = ', ' .. gear.charges .. ' charges';
            elseif gear.charges == 1 and gear.max > 1 then
                charges = ', 1 charge';
            end
            say(gear.name .. ': ' .. state .. charges);
        end
    end
    if count == 0 then say('You wear no gear that has a use.'); end
end

local function not_worn(inv, text)
    for _, bag in ipairs(BAGS) do
        local list = {};
        for slot = 1, inv:GetContainerCountMax(bag[1]) do
            local gear = read_gear(inv, bag[1], slot);
            if gear ~= nil and gear.usable then list[#list + 1] = gear; end
        end
        local found = matching(list, text)[1];
        if found ~= nil then
            return ('You are not wearing %s. It is in %s: put it on first.'):format(found.name, bag[2]);
        end
    end
    return ('You wear nothing that fits "%s". /usegear lists what you can use.'):format(text);
end

local function send_use(gear)
    local party = AshitaCore:GetMemoryManager():GetParty();
    local id, index = party:GetMemberServerId(0), party:GetMemberTargetIndex(0);
    if id == 0 or index == 0 then
        say('Not now: you are changing zones.', true);
        return;
    end

    -- header (id, length in words times 2, sync), UniqueNo, ItemNum, ActIndex, PropertyItemIndex, padding, Category
    AshitaCore:GetPacketManager():AddOutgoingPacket(0x37, {
        0x37, 0x0A, 0x00, 0x00,
        id % 256, math.floor(id / 0x100) % 256, math.floor(id / 0x10000) % 256, math.floor(id / 0x1000000) % 256,
        0x00, 0x00, 0x00, 0x00,
        index % 256, math.floor(index / 256) % 256, gear.slot, 0x00,
        gear.bag, 0x00, 0x00, 0x00,
    });
    waiting = { name = gear.name, player = id, till = os.clock() + ANSWER_WAIT };
    say('Using ' .. gear.name .. '. Stand still until it is done.');
end

local function use(inv, text)
    local found = matching(worn_gear(inv), text);
    if #found == 0 then
        say(not_worn(inv, text), true);
        return;
    end

    local usable = {};
    for _, gear in ipairs(found) do
        if gear.usable then usable[#usable + 1] = gear; end
    end
    if #usable == 0 then
        say(found[1].name .. ' has no use.', true);
        return;
    end

    local different = names(usable);
    if #different > 1 then
        say(('"%s" fits %s. Type more of the name.'):format(text, table.concat(different, ' and ')), true);
        return;
    end

    -- the same piece worn twice: one with a charge first, then the shorter wait
    table.sort(usable, function (a, b)
        if (a.charges > 0) ~= (b.charges > 0) then return a.charges > 0; end
        return a.wait < b.wait;
    end);

    local gear = usable[1];
    if gear.targets ~= 0 and bit.band(gear.targets, ON_SELF) == 0 then
        say(gear.name .. ' cannot be used on yourself, and /usegear does only that.', true);
    elseif gear.charges == 0 then
        say(gear.name .. ' has no charge left.', true);
    elseif gear.wait > 0 then
        say(gear.name .. ' is not ready: ' .. seconds(gear.wait) .. ' left.', true);
    elseif in_mog_house then
        say('Not in the Mog House: go outside to use ' .. gear.name .. '.', true);
    else
        send_use(gear);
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
    else
        use(inv, text);
    end
end);

ashita.events.register('packet_in', 'usegear_packet_in', function (e)
    if e.id == 0x00A then
        waiting = nil;
        if #e.data > 0x80 then in_mog_house = e.data:byte(0x81) == 1 or e.data:byte(0x81) == 5; end
    elseif waiting ~= nil and e.id == 0x028 and #e.data >= 11 then
        -- the player's own action: caster (32 bits) from byte 5, then 6 + 4 bits, then its kind (4 bits)
        local kind = math.floor(e.data:byte(11) / 4) % 16;
        if u32(e.data, 6) == waiting.player and kind == ITEM_START then waiting = nil; end
    elseif waiting ~= nil and e.id == 0x029 and #e.data >= 8 then
        -- the game shows this line itself ("You cannot use that item.")
        if u32(e.data, 5) == waiting.player then waiting = nil; end
    end
end);

ashita.events.register('d3d_present', 'usegear_present', function ()
    if waiting ~= nil and os.clock() > waiting.till then
        local name = waiting.name;
        waiting = nil;
        say('The server did not start ' .. name .. '. It does not in the Mog House, in a cutscene or while you do something else.', true);
    end
end);
