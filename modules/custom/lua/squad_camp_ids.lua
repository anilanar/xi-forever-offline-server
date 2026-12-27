-----------------------------------
-- Monster ids on the camp puller's list (Anil, 2026-12-27, coordinator issue 506). squad.lua asks this file; it defines no globals.
--
--   !squad camp want #126                      one exact monster; several and names mixed: want #126 #127 Wild_Sheep
--   !squad camp want add <names and ids>       puts them on the list, never takes one off
--   !squad camp want remove <names and ids>    takes them off; remove ids = every id, the names stay
--
-- An id is written as #126 (the hex index, as trackid shows it), 126 or 0D3 (it starts with a digit), 0x126, or the full number
-- 17187110. One name alone still toggles, as before. An id never toggles and neither does a line with several, so a list sent
-- twice stays on. A name of several words may be typed with spaces when such a monster lives in the area.
--
-- c.want keeps ids as #126 between the names, in the list's order; c.wantNames has their monsters' names for the texts. An id
-- pulls that one monster, a notorious one too. Everything else of campPick holds for it as for a name: level limit, range,
-- floors, other players, links, the two minutes a monster is left alone, and its place on the list for the pull priority.
-----------------------------------
local I = {}

I.MAX_IDS   = 40  -- ids on one list
I.LABEL_MAX = 58  -- bytes of the list in a chat line once ids are on it (the game cuts a line after 150)
I.LINE_MAX  = 110 -- bytes of the list in one line for the menu

local ID_BASE = 0x01000000 -- full id = ID_BASE + zone * 4096 + index

function I.token(index)
    return string.format('#%03X', index)
end

-- the index of a list entry, nil for a name
function I.index(entry)
    local hex = string.match(tostring(entry), '^#(%x%x%x)$')
    return hex and tonumber(hex, 16) or nil
end

-- one typed word: its index; nil when it is a name; nil and why when it is an id that cannot be used here
function I.parse(word, zoneId)
    local hash, body = string.match(word, '^(#?)(.*)$')
    if string.match(body, '^%d%d%d%d%d+$') then
        local id = tonumber(body)
        if id <= ID_BASE or id >= ID_BASE * 2 then
            return nil, 'not a monster id'
        elseif math.floor((id - ID_BASE) / 4096) ~= zoneId then
            return nil, 'a monster of another area'
        end

        return id % 4096
    end

    local hex = string.match(body, '^0[xX](%x+)$')
    if hex == nil and (hash == '#' or string.match(body, '^%d')) then
        hex = string.match(body, '^%x+$')
    end

    if hex ~= nil then
        local index = tonumber(hex, 16)
        if index < 1 or index > 4095 then
            return nil, 'no such monster here'
        end

        return index
    end

    return nil, hash == '#' and 'not a monster id' or nil
end

-- the area's monsters by index, also the ones that are down
local function monsters(player)
    local byIndex, zone = {}, player:getZone()
    for _, mob in ipairs(zone ~= nil and zone:getMobs() or {}) do
        pcall(function()
            byIndex[mob:getID() % 4096] = mob
        end)
    end

    return byIndex
end

-- { [index] = place on the list } for campPick
function I.ranks(list)
    local ranks = {}
    for place, entry in ipairs(list) do
        local index = I.index(entry)
        if index ~= nil then
            ranks[index] = place
        end
    end

    return ranks
end

-- parts joined with ', ' up to max bytes, then "and 3 more"
local function short(parts, max)
    local text = ''
    for i, part in ipairs(parts) do
        local longer = i == 1 and part or (text .. ', ' .. part)
        if i > 1 and #longer > max then
            return string.format('%s and %d more', text, #parts - i + 1)
        end

        text = longer
    end

    return text
end

local function plain(name)
    return (string.gsub(tostring(name), '_', ' '))
end

local function entryLabel(c, entry)
    if I.index(entry) == nil then
        return plain(entry)
    end

    return string.format('%s %s', plain(c.wantNames ~= nil and c.wantNames[entry] or 'Monster'), entry)
end

-- the list for the chat lines and the menu: "Forest Hare #126, Wild Sheep"
function I.label(c, list)
    local parts, ids = {}, false
    for i, entry in ipairs(list) do
        parts[i] = entryLabel(c, entry)
        ids = ids or I.index(entry) ~= nil
    end

    return ids and short(parts, I.LABEL_MAX) or table.concat(parts, ', ')
end

-- the camp goes to another area: its ids mean other monsters there
function I.moved(c, list, zoneId)
    if c.zone == zoneId then
        return
    end

    local names = {}
    for _, entry in ipairs(list) do
        if I.index(entry) == nil then
            names[#names + 1] = entry
        end
    end

    c.want, c.wantNames = #names > 0 and table.concat(names, ',') or nil, nil
end

-- what was typed, as { { index = } | { name = } | { bad = , why = } }. known(name): a monster of the area or of the list
local function read(text, zoneId, known)
    local items = {}
    for piece in string.gmatch(text, '[^,]+') do
        local run = {}
        local function flush()
            local joined = table.concat(run, '_')
            if #run > 1 and known(joined) then
                run = { joined }
            end

            for _, name in ipairs(run) do
                items[#items + 1] = { name = name }
            end

            run = {}
        end

        for word in string.gmatch(piece, '%S+') do
            local index, why = I.parse(word, zoneId)
            if index ~= nil or why ~= nil then
                flush()
                items[#items + 1] = { index = index, bad = index == nil and word or nil, why = why }
            else
                run[#run + 1] = word
            end
        end

        flush()
    end

    return items
end

-- !squad camp want <args>. Returns the new list; false when everything is said and nothing changed; or nil and the text that is
-- left for squad.lua's own way (one name: it toggles, +Name, -Name, any). list = campWants(c), matches = campNameMatches
function I.command(player, c, args, list, matches, say)
    local words = {}
    for word in string.gmatch(table.concat(args, ' '), '%S+') do
        words[#words + 1] = word
    end

    local mode = string.lower(words[1] or '')
    if mode == 'add' or mode == 'remove' then
        table.remove(words, 1)
    else
        mode = nil
    end

    local text = table.concat(words, ' ')
    if mode == 'add' and (string.lower(text) == 'any' or string.lower(text) == 'all') then
        return nil, 'any'
    elseif c.zone ~= player:getZoneID() then
        say(player, 'Your camp is in another area: set one here first (!squad camp).')
        return false
    end

    local sign, id = string.match(text, '^([+-])([#%d]%S*)$') -- (+#126 and -#126, as +Name and -Name)
    if mode == nil and sign ~= nil then
        mode, text = sign == '+' and 'add' or 'remove', id
    end

    local byIndex = nil -- (read only when it is needed: a click on one name does not walk the area)
    local function around()
        byIndex = byIndex or monsters(player)
        return byIndex
    end

    local function find(name)
        for place, entry in ipairs(list) do
            if matches(entry, name) then
                return place
            end
        end
    end

    local function known(name)
        if find(name) ~= nil then
            return true
        end

        for _, mob in pairs(around()) do
            local ok, same = pcall(function() return matches(mob:getName(), name) end)
            if ok and same then
                return true
            end
        end

        return false
    end

    local items = read(text, c.zone, known)
    if mode == nil and (#items == 0 or (#items == 1 and items[1].name ~= nil)) then
        return nil, #items == 1 and items[1].name or nil
    elseif #items == 0 then
        say(player, 'Use !squad camp want add <names or ids>, or !squad camp want remove <names or ids>, for example add #126 Wild_Sheep.')
        return false
    end

    c.wantNames = c.wantNames or {}
    local word = mode == 'remove' and string.lower(text) or ''
    if word == 'all' or word == 'any' then
        c.wantNames = {}
        return {}
    end

    local changed, refused, new, ids = false, {}, {}, 0
    for _, entry in ipairs(list) do
        ids = ids + (I.index(entry) ~= nil and 1 or 0)
    end

    if word == 'ids' then
        for place = #list, 1, -1 do
            if I.index(list[place]) ~= nil then
                table.remove(list, place)
                changed = true
            end
        end

        if not changed then
            say(player, 'There is no id on the list. It stays as it was.')
            return false
        end

        items = {}
    end

    for _, item in ipairs(items) do
        local entry = item.name or (item.index ~= nil and I.token(item.index)) or nil
        local place = entry ~= nil and find(entry) or nil
        if entry == nil then
            refused[#refused + 1] = string.format('%s (%s)', item.bad, item.why)
        elseif mode == 'remove' then
            if place ~= nil then
                table.remove(list, place)
                changed = true
            else
                refused[#refused + 1] = plain(entry)
            end
        elseif place ~= nil then
            changed = true -- (on the list already: it stays, and the list is said again)
        elseif item.name ~= nil then
            list[#list + 1] = entry
            changed = true
        elseif around()[item.index] == nil then
            refused[#refused + 1] = string.format('%s (no such monster here)', entry)
        elseif ids >= I.MAX_IDS then
            refused[#refused + 1] = string.format('%s (at most %d ids)', entry, I.MAX_IDS)
        else
            local mob = around()[item.index]
            list[#list + 1] = entry
            c.wantNames[entry] = mob:getName()
            changed, ids = true, ids + 1
            new[#new + 1] = string.format('%s: id %d, level %d, %s%s.', entryLabel(c, entry), mob:getID(), mob:getMainLvl(),
                mob:isAlive() and 'up now' or 'down now', mob:isNM() and ', a notorious monster' or '')
        end
    end

    if #refused > 0 then
        say(player, string.format('%s: %s.%s', mode == 'remove' and 'Not on the list' or 'Not added', short(refused, 90),
            changed and '' or ' The list stays as it was.'))
    end

    if #new <= 3 then
        for _, line in ipairs(new) do
            say(player, line)
        end
    end

    return changed and list or false
end

-- For the menu. campids|1: this server takes ids (without it the menu shows no button for them); campid|126|Forest_Hare|1: one
-- per id on the list, 1 = up now. An older menu ignores both, and shows an id by its #126 in the pull order.
-- The list itself is squad.lua's campwant line. One that is too long for a chat line goes in parts, campwant and campwantmore.
function I.panelLines(player, c, list)
    local lines, text, key = {}, '', 'campwant'
    if I.long(c) then
        for _, entry in ipairs(list) do
            if text ~= '' and #text + #entry + 1 > I.LINE_MAX then
                lines[#lines + 1] = string.format('squadpanel:%s|%s', key, text)
                text, key = '', 'campwantmore'
            end

            text = text == '' and entry or (text .. ',' .. entry)
        end

        lines[#lines + 1] = string.format('squadpanel:%s|%s', key, text)
    end

    lines[#lines + 1] = 'squadpanel:campids|1'
    local byIndex = next(I.ranks(list)) ~= nil and monsters(player) or {}
    for _, entry in ipairs(list) do
        local index = I.index(entry)
        if index ~= nil then
            local mob = byIndex[index]
            lines[#lines + 1] = string.format('squadpanel:campid|%s|%s|%d', string.sub(entry, 2),
                c.wantNames ~= nil and c.wantNames[entry] or 'Monster', mob ~= nil and mob:isAlive() and 1 or 0)
        end
    end

    return lines
end

function I.long(c)
    return #(c.want or '') > I.LINE_MAX
end

return I
