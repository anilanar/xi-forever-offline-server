-- The usegear addon (addons/usegear/usegear.lua, coordinator issue 663). The real addon runs with a stand-in Ashita: bags,
-- worn slots, a clock, and a list of the packets it sends. The packets are compared with the server's own structs.
-- For a piece that is carried only (issue 669) a stand-in server answers: it puts gear on, takes off what a piece covers, starts
-- the equip delay and refuses what the real one refuses (charutils EquipItem, 0x050_equip_set.cpp, 0x037_item_use.cpp).
--   luajit test_usegear.lua <server>/modules/custom/lua          (the addon is taken from <server>/addons/usegear)
local LUA  = assert(arg[1], 'usage: test_usegear.lua <lua folder>')
local ROOT = LUA .. '/../../..'
local passed, failed = 0, 0
local realPrint = print
local function check(c, label) if c then passed = passed + 1 else failed = failed + 1 io.write('FAIL: ', label, '\n') end end

local EPOCH = 1009810800
local NOW   = 1800000000
local RING1, RING2, EAR1, MAIN, BACK, AMMO = 13, 14, 11, 0, 15, 3

local W -- the world, made new for each case
local handlers, lines, sent = {}, {}, {}
print = function(s) lines[#lines + 1] = (tostring(s):gsub('[\30\31].', '')) end

local function u32(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256) end
-- what the server writes into the item (0x020_item_attr.cpp): the kind, the charges, two free bytes, next use, end of the equip delay
local function extra(charges, reuse, delay)
    local ready = charges > 0 and (reuse or 0) <= 0 and (delay or 0) <= 0
    local flags = 0x80 + (charges == 0 and 0x20 or 0) + (ready and 0x40 or 0)
    return string.char(1, charges, 0, flags) .. u32(NOW - EPOCH + (reuse or -999)) .. u32(NOW - EPOCH + (delay or -999)) .. string.rep('\0', 16)
end

local RES = {
    [28540] = { Name = { 'Warp Ring' },     Type = 5, MaxCharges = 1,  Targets = 1 },
    [26176] = { Name = { 'Dim. Ring (Dem)' }, LogNameSingular = { 'dimensional ring (Dem)' }, Type = 5, MaxCharges = 1, Targets = 1 },
    [15761] = { Name = { 'Empress Band' },  Type = 5, MaxCharges = 7,  Targets = 1 },
    [14790] = { Name = { 'Reraise Earring' }, Type = 5, MaxCharges = 10, Targets = 1 },
    [17040] = { Name = { 'Warp Cudgel' },   Type = 4, MaxCharges = 30, Targets = 1 },
    [13280] = { Name = { 'Sniper\'s Ring' }, Type = 5, MaxCharges = 0,  Targets = 0 },
    [18000] = { Name = { 'Soultrapper' },   Type = 4, MaxCharges = 5,  Targets = 4 },
    [4112]  = { Name = { 'Potion' },        Type = 7, MaxCharges = 0,  Targets = 1 },
    [19999] = { Name = { '100% Ring' },     Type = 5, MaxCharges = 3,  Targets = 1 },
}

local inv = {
    GetEquippedItem = function(_, slot) return W.worn[slot] and { Slot = slot, Index = W.worn[slot] } or { Slot = slot, Index = 0 } end,
    GetContainerItem = function(_, bag, slot) return W.bags[bag] and W.bags[bag][slot] or { Id = 0, Count = 0, Extra = '' } end,
    GetContainerCountMax = function(_, bag) return W.bags[bag] and 80 or 0 end,
}
local party = { GetMemberServerId = function() return W.id end, GetMemberTargetIndex = function() return W.index end,
    GetMemberTP = function() return W.tp end }
local entity = { GetStatus = function() return W.status end, GetRace = function() return W.race end }
local me = { GetMainJob = function() return W.job end, GetMainJobLevel = function() return W.level end,
    GetJobLevel = function() return W.trueLevel end, GetIsZoning = function() return W.zoning and 1 or 0 end,
    GetBuffs = function() return W.buffs end }
AshitaCore = {
    GetMemoryManager   = function() return { GetInventory = function() return inv end, GetParty = function() return party end,
        GetEntity = function() return entity end, GetPlayer = function() return me end } end,
    GetInstallPath     = function() return 'C:\\stand-in' end,
    GetResourceManager = function() return { GetItemById = function(_, id) return RES[id] end } end,
    GetPacketManager   = function() return { AddOutgoingPacket = function(_, id, p) sent[#sent + 1] = { id = id, bytes = p } end } end,
}
addon  = { path = ROOT .. '/addons/usegear' }
ashita = { events = { register = function(name, _, fn) handlers[name] = fn end }, fs = { create_directory = function() return true end } }
-- the files of the addon, kept in memory
local files, realOpen, realRemove = {}, io.open, os.remove
io.open = function(path, mode)
    if not path:find('stand-in', 1, true) then return realOpen(path, mode) end
    if mode == 'w' then
        local parts = {}
        return { write = function(_, ...) for _, t in ipairs({ ... }) do parts[#parts + 1] = t end return true end,
            close = function() files[path] = table.concat(parts) return true end }
    end
    if not files[path] then return nil end
    return { read = function() return files[path] end, close = function() return true end }
end
os.remove = function(path)
    if not path:find('stand-in', 1, true) then return realRemove(path) end
    files[path] = nil
    return true
end
package.preload['common'] = function() return true end
package.preload['chat'] = function()
    local same = function(s) return s end
    return { header = function(s) return '[' .. s .. '] ' end, message = same, error = same, success = same }
end
local clock = 100
package.preload['ffxi.time'] = function() return { get_unix_timestamp = function() return NOW end } end
os.clock = function() return clock end

dofile(ROOT .. '/addons/usegear/usegear.lua')
check(addon.name == 'usegear', 'the addon has its name')
lines = {}

-- bag: { [slot] = { item id, extra } }
local function world(bags, worn)
    W = { id = 0x01020304, index = 0x0456, bags = {}, worn = worn or {}, tp = 0, status = 0, race = 1, job = 1, level = 75,
        trueLevel = 75, buffs = {} }
    for bag, items in pairs(bags) do
        W.bags[bag] = {}
        for slot, it in pairs(items) do W.bags[bag][slot] = { Id = it[1], Count = 1, Extra = it[2] or string.rep('\0', 28), Flags = 0 } end
    end
end
local function at(bag, slot) return bag * 256 + slot end
local function run(cmd)
    lines, sent = {}, {}
    local e = { command = cmd, blocked = false }
    handlers.command(e)
    return table.concat(lines, '\n'), e.blocked
end
local function has(s, part) return s:find(part, 1, true) ~= nil end

-- the packet, field by field, against the struct of the server
do
    world({ [0] = {}, [11] = { [7] = { 28540, extra(1) } } }, { [RING1] = at(11, 7) })
    local out = run('/usegear warp')
    check(#sent == 1 and sent[1].id == 0x37, 'a ready ring in Wardrobe 3 sends one item-use packet')
    check(has(out, 'Warp Ring') and #lines == 1, 'and says so in one line: ' .. out)

    local ffi = require('ffi')
    local f = assert(io.open(ROOT .. '/src/map/packets/c2s/0x037_item_use.h', 'r'))
    local body = f:read('*a'):gsub('\r', ''):gsub('//[^\n]*', ''):match('GP_CLI_COMMAND_ITEM_USE,(.-)%);')
    f:close()
    ffi.cdef('typedef struct { uint8_t head[4]; ' .. body .. ' } item_use_t;')
    local bytes = sent[1].bytes
    check(#bytes == ffi.sizeof('item_use_t'), 'the packet is as long as the struct')
    local raw = ffi.new('uint8_t[?]', #bytes, bytes)
    local p = ffi.cast('item_use_t*', raw)
    check(p.head[0] == 0x37 and p.head[1] == #bytes / 2, 'the header holds the id and the size')
    check(p.UniqueNo == W.id and p.ActIndex == W.index, 'the target is the player')
    check(p.ItemNum == 0 and p.PropertyItemIndex == 7 and p.Category == 11, 'item number 0, the slot and the wardrobe')
end

-- every bag that gear can be worn from
for _, bag in ipairs({ 0, 8, 10, 11, 12, 13, 14, 15, 16 }) do
    world({ [bag] = { [80] = { 28540, extra(1) } } }, { [RING2] = at(bag, 80) })
    run('/usegear WARP RING')
    check(#sent == 1 and sent[1].bytes[15] == 80 and sent[1].bytes[17] == bag, 'works from container ' .. bag)
end

-- names
do
    world({ [8] = { [1] = { 28540, extra(1) }, [2] = { 17040, extra(12) }, [3] = { 26176, extra(1) }, [4] = { 13280 } } },
        { [RING1] = at(8, 1), [MAIN] = at(8, 2), [RING2] = at(8, 3), [EAR1] = at(8, 4) })
    local out = run('/usegear warp')
    check(#sent == 0 and has(out, 'Warp Ring') and has(out, 'Warp Cudgel') and #lines == 1, 'two pieces fit: it asks for more of the name: ' .. out)
    run('/usegear cudg')
    check(#sent == 1 and sent[1].bytes[15] == 2, 'a part in the middle of the name is enough')
    run('/usegear dimensional')
    check(#sent == 1 and sent[1].bytes[15] == 3, 'the long name works too')
    run('/usegear dim. ring (')
    check(#sent == 1 and sent[1].bytes[15] == 3, 'signs in the name are plain text')
    run('/usegear "warp ring"')
    check(#sent == 1 and sent[1].bytes[15] == 1, 'quotes are fine')
    out = run('/usegear sniper')
    check(#sent == 0 and has(out, 'Sniper\'s Ring') and has(out, 'no use'), 'a worn piece without a use: ' .. out)
end

-- why not
do
    world({ [0] = { [1] = { 4112 } }, [12] = { [5] = { 28540, extra(1) } } }, {})
    local out = run('/usegear xyz')
    check(#sent == 0 and has(out, 'xyz') and #lines == 1, 'not found: ' .. out)
    out = run('/usegear potion')
    check(#sent == 0 and #lines == 1 and has(out, 'potion'), 'a potion is no gear: ' .. out)

    world({ [8] = { [1] = { 15761, extra(0) } } }, { [RING1] = at(8, 1) })
    out = run('/usegear empress')
    check(#sent == 0 and has(out, 'no charge'), 'no charge left: ' .. out)

    world({ [8] = { [1] = { 15761, extra(3, 725, 5) } } }, { [RING1] = at(8, 1) })
    out = run('/usegear empress')
    check(#sent == 0 and has(out, '725 seconds'), 'reuse time left: ' .. out)

    world({ [8] = { [1] = { 15761, extra(3, -5, 6) } } }, { [RING1] = at(8, 1) })
    out = run('/usegear empress')
    check(#sent == 0 and has(out, '6 seconds'), 'just put on: ' .. out)
    NOW = NOW + 6
    run('/usegear empress')
    check(#sent == 1, 'six seconds later it is used')
    NOW = NOW - 6

    world({ [8] = { [1] = { 18000, extra(3) } } }, { [AMMO] = at(8, 1) })
    out = run('/usegear soul')
    check(#sent == 0 and has(out, 'yourself'), 'a piece for a target: ' .. out)

    world({ [8] = { [1] = { 28540, extra(1) } } }, { [RING1] = at(8, 1) })
    W.index = 0
    out = run('/usegear warp')
    check(#sent == 0 and #lines == 1, 'nothing is sent while zoning: ' .. out)
end

-- the same ring twice: the one that is ready
do
    world({ [8] = { [1] = { 15761, extra(3, 50) }, [2] = { 15761, extra(3) } } }, { [RING1] = at(8, 1), [RING2] = at(8, 2) })
    run('/usegear empress')
    check(#sent == 1 and sent[1].bytes[15] == 2, 'of two equal rings the ready one is used')
end

-- the list
do
    world({ [0] = { [9] = { 14790, extra(0) } }, [8] = { [1] = { 15761, extra(3, 725) }, [2] = { 28540, extra(1) }, [3] = { 13280 }, [4] = { 17040, extra(9) } },
            [16] = { [2] = { 19999, extra(2) } } },
        { [RING1] = at(8, 1), [RING2] = at(8, 2), [EAR1] = at(0, 9), [MAIN] = at(16, 2), [BACK] = at(8, 3) })
    local out = run('/usegear')
    check(#sent == 0, 'the list sends nothing')
    check(has(out, 'Empress Band') and has(out, '3 charges') and has(out, '725 seconds'), 'charges and wait: ' .. out)
    check(has(out .. '\n', 'Warp Ring: ready\n'), 'a ready piece')
    check(has(out, 'Reraise Earring') and has(out, 'no charge'), 'an empty piece')
    check(not has(out, 'Sniper'), 'no piece without a use')
    check(has(out, 'Warp Cudgel: ready') and has(out, 'Wardrobe 1') and has(out, 'not worn'), 'a carried piece that is ready, and where it is')
    check(not has(out, '%'), 'never a percent sign in the chat')
    world({ [8] = { [3] = { 13280 } } }, { [RING1] = at(8, 3) })
    out = run('/usegear')
    check(#lines == 1, 'nothing with a use: one line: ' .. out)
end

-- the answer of the server
local function answer(id, data) handlers.packet_in({ id = id, data = data, size = #data }) end
local function frame(seconds) clock = clock + seconds handlers.d3d_present() end
do
    local function use()
        world({ [8] = { [1] = { 28540, extra(1) } } }, { [RING1] = at(8, 1) })
        run('/usegear warp')
        lines = {}
    end
    local start  = '\40\0\0\0\20' .. u32(0x01020304) .. string.char(1, 9 * 4) .. string.rep('\0', 20) -- 6 bits, 4 bits, then the kind
    local swing  = '\40\0\0\0\20' .. u32(0x01020304) .. string.char(1, 1 * 4) .. string.rep('\0', 20)
    local other  = '\40\0\0\0\20' .. u32(0x01020305) .. string.char(1, 9 * 4) .. string.rep('\0', 20)
    local refuse = '\41\0\0\0' .. u32(0x01020304) .. string.rep('\0', 20)

    use() answer(0x028, start) frame(10)
    check(#lines == 0, 'the server started it: no more lines')
    use() answer(0x029, refuse) frame(10)
    check(#lines == 0, 'the server refused with its own line: no more lines')
    use() answer(0x028, swing) answer(0x028, other) frame(1)
    check(#lines == 0, 'it waits a moment')
    frame(10) frame(10)
    check(#lines == 1 and has(lines[1], 'Mog House'), 'no answer: one line: ' .. tostring(lines[1]))
    use() answer(0x00A, string.rep('\0', 260)) frame(10)
    check(#lines == 0, 'after a zone change it no longer waits')
end

-- the Mog House, known from the zone-in packet (LoginState 1, the field that vanasync reads too)
do
    local function zonein(state) answer(0x00A, string.rep('\0', 0x80) .. u32(state) .. string.rep('\0', 128)) end
    world({ [8] = { [1] = { 28540, extra(1) } } }, { [RING1] = at(8, 1) })
    zonein(1)
    local out = run('/usegear warp')
    check(#sent == 0 and has(out, 'Mog House'), 'not in the Mog House: ' .. out)
    zonein(5)
    run('/usegear warp')
    check(#sent == 0, 'nor after logging in inside it')
    zonein(2)
    run('/usegear warp')
    check(#sent == 1, 'outside again')
end

-- other commands are left alone
do
    local _, blocked = run('/usegear')
    check(blocked, 'its own command stays here')
    for _, c in ipairs({ '/use', '/usegearx', '/say /usegear', '' }) do
        _, blocked = run(c)
        check(not blocked and #lines == 0, 'left alone: ' .. c)
    end
    _, blocked = run('/UseGear warp')
    check(blocked and #sent == 1, 'capitals are fine')
end

-----------------------------------
-- Pieces that are carried, not worn (issue 669)
-----------------------------------
local HEAD, BODY, WAIST, SUB, RANGED = 4, 5, 10, 1, 2
local WARD3 = 11
-- what the client knows of a piece: slots, jobs (bit = job id), races (bit = race), level
local ALL_JOBS, ALL_RACES = 0x7FFFFE, 0x1FE
local function wearable(id, slots, level, delay, more)
    local res = RES[id]
    res.Slots, res.Level, res.CastDelay, res.Jobs, res.Races = slots, level or 1, delay or 8, ALL_JOBS, ALL_RACES
    for k, v in pairs(more or {}) do res[k] = v end
end
for id, name in pairs({ [100] = 'Old Ring', [101] = 'Other Ring', [102] = 'Old Sword', [103] = 'Old Shield', [104] = 'Old Hat',
    [105] = 'Old Coat', [106] = 'Old Bow', [107] = 'Old Arrow', [108] = 'Set Ring' }) do RES[id] = { Name = { name }, Type = 5, MaxCharges = 0, Targets = 0 } end
RES[200]   = { Name = { 'Magic Cloak' }, Type = 5, MaxCharges = 5, Targets = 1 }
RES[15290] = { Name = { 'Haste Belt' }, Type = 5, MaxCharges = 20, Targets = 1 }
RES[201]   = { Name = { 'Magic Dart' }, Type = 4, MaxCharges = 5, Targets = 1 }
wearable(28540, 0x6000) wearable(15761, 0x6000) wearable(17040, 0x3, 36, 3) wearable(200, 0x20) wearable(15290, 0x400, 1, 5)
wearable(100, 0x6000) wearable(101, 0x6000) wearable(102, 0x3) wearable(103, 0x2) wearable(104, 0x10) wearable(105, 0x20)
wearable(106, 0x4) wearable(107, 0x8) wearable(108, 0x6000) wearable(201, 0x8)
local COVERS = { [200] = { HEAD } } -- the cloak takes the hat off, and a hat the cloak

-- the stand-in server: what the addon sent since the last look
local ME = 0x01020304
local seen, inbox
local function actor(kind, action)
    -- 32 bits caster, 6 bits targets, 4 bits results, 4 bits kind, 32 bits action
    action = action or 0
    return '\40\0\0\0\20' .. u32(ME) .. string.char(1, kind * 4 + (action % 4) * 64) .. u32(math.floor(action / 4)) .. string.rep('\0', 20)
end
local ITEM_USE, INTERRUPT = 0x74696163, 0x74697073
local function idAt(index) return W.bags[math.floor(index / 256)] and W.bags[math.floor(index / 256)][index % 256] and W.bags[math.floor(index / 256)][index % 256].Id end
local function serverEquip(slot, kind, bag)
    if W.status == 4 or W.zoning or W.refuseEquip then return end
    if slot == 0 then W.worn[kind] = nil return end
    local index = at(bag, slot)
    local id    = idAt(index)
    if not id then return end
    for _, other in pairs(W.worn) do if other == index then return end end
    check(bit.band(RES[id].Slots, bit.lshift(1, kind)) ~= 0, 'only slots the piece goes in')
    if (kind <= 2) then W.tp = 0 end
    for _, covered in ipairs(COVERS[id] or {}) do W.worn[covered] = nil end
    for s, other in pairs(W.worn) do
        for _, covered in ipairs(COVERS[idAt(other)] or {}) do if covered == kind then W.worn[s] = nil end end
    end
    if id == 201 then W.worn[RANGED] = nil end
    W.worn[kind] = index
    local it = W.bags[bag][slot]
    if it.Extra:byte(1) == 1 then
        it.Extra = extra(it.Extra:byte(2), -999, RES[id].CastDelay)
        W.readyAt = clock + RES[id].CastDelay
    end
end
local function serverUse(slot, bag)
    W.uses = (W.uses or 0) + 1
    local on = false
    for _, index in pairs(W.worn) do on = on or index == at(bag, slot) end
    if W.silent then return end
    if not on or clock < (W.readyAt or 0) or W.refuseUse then
        answer(0x029, '\41\0\0\0' .. u32(ME) .. string.rep('\0', 20))
        return
    end
    answer(0x028, actor(9, ITEM_USE))
    W.castEnd = clock + 8
end
-- one second at a time; the server's work reaches the client before the next frame
local function tick(n)
    for _ = 1, n or 1 do
        clock, NOW = clock + 1, NOW + 1
        handlers.d3d_present()
        while seen < #sent do
            seen = seen + 1
            local b = sent[seen].bytes
            if sent[seen].id == 0x50 then serverEquip(b[5], b[6], b[7]) else serverUse(b[15], b[17]) end
        end
        if W.castEnd and clock >= W.castEnd then
            W.castEnd = nil
            W.done    = (W.done or 0) + 1
            answer(0x028, actor(5, 28540))
        end
    end
end
local function start(cmd)
    local out = run(cmd)
    seen = 0
    return out
end
local function said(part) return has(table.concat(lines, '\n'), part) end
local function count(part)
    local n = 0
    for _, l in ipairs(lines) do if has(l, part) then n = n + 1 end end
    return n
end
local function same(want)
    for s = 0, 15 do if W.worn[s] ~= want[s] then return false end end
    return true
end
local function noFile() return next(files) == nil end
local function zone(state)
    answer(0x00A, '\0\0\0\0' .. u32(ME) .. string.rep('\0', 0x80 - 8) .. u32(state or 2) .. string.rep('\0', 128))
end
local function fresh(worn)
    files = {}
    world({ [0]     = { [1] = { 100 }, [2] = { 101 }, [3] = { 102 }, [4] = { 103 }, [5] = { 104 }, [6] = { 105 }, [7] = { 106 }, [8] = { 107 }, [9] = { 108 } },
            [WARD3] = { [7] = { 28540, extra(1) }, [8] = { 200, extra(5) }, [9] = { 17040, extra(9) }, [10] = { 15290, extra(9) }, [11] = { 201, extra(3) } } },
        worn or { [RING1] = 1, [RING2] = 2, [MAIN] = 3, [SUB] = 4, [HEAD] = 5, [BODY] = 6, [RANGED] = 7, [AMMO] = 8 })
    local copy = {}
    for k, v in pairs(W.worn) do copy[k] = v end
    zone(2)
    seen = 0
    sent = {}
    frame(20)
    return copy
end

-- the equip packet, field by field
do
    fresh()
    start('/usegear warp ring')
    check(#sent == 1 and sent[1].id == 0x50, 'a carried ring is put on first')
    local ffi = require('ffi')
    local f = assert(io.open(ROOT .. '/src/map/packets/c2s/0x050_equip_set.h', 'r'))
    local body = f:read('*a'):gsub('\r', ''):gsub('//[^\n]*', ''):match('GP_CLI_COMMAND_EQUIP_SET,(.-)%);')
    f:close()
    ffi.cdef('typedef struct { uint8_t head[4]; ' .. body .. ' } equip_set_t;')
    local bytes = sent[1].bytes
    check(#bytes % 4 == 0 and #bytes >= ffi.sizeof('equip_set_t'), 'the packet holds the struct, in whole words')
    local p = ffi.cast('equip_set_t*', ffi.new('uint8_t[?]', #bytes, bytes))
    check(p.head[0] == 0x50 and p.head[1] == #bytes / 2, 'its header')
    check(p.PropertyItemIndex == 7 and p.EquipKind == RING1 and p.Category == WARD3, 'the slot, the ring finger and the wardrobe')
end

-- the whole way
do
    local before = fresh()
    start('/usegear warp ring')
    tick(4)
    check(W.worn[RING1] == at(WARD3, 7) and W.uses == nil, 'it is on, and waits')
    check(not noFile(), 'the old gear is written down')
    tick(30)
    check(W.uses == 1 and W.done == 1, 'used once, after the equip delay')
    check(same(before), 'the old gear is back')
    check(noFile(), 'and the note is gone')
    check(count('seconds') == 1, 'the seconds are said once: ' .. table.concat(lines, ' | '))
    check(count('old gear is back') == 1, 'and that the gear is back, once')
    local n = #sent
    tick(60)
    check(#sent == n, 'then it is quiet')

    before = fresh({ [RING1] = 1 })
    start('/usegear warp ring') tick(4)
    check(W.worn[RING1] == 1 and W.worn[RING2] == at(WARD3, 7), 'an empty finger is taken first')
    tick(30)
    check(W.done == 1 and same(before), 'and is empty again')
end

-- slots the piece covers, weapons, ammo
do
    local before = fresh()
    start('/usegear cloak') tick(3)
    check(W.worn[BODY] == at(WARD3, 8) and W.worn[HEAD] == nil, 'the cloak takes the hat off')
    tick(30)
    check(W.done == 1 and same(before), 'hat and coat are back')

    before = fresh({ [HEAD] = 5 })
    W.worn[HEAD], W.worn[BODY] = nil, at(WARD3, 8)
    W.bags[0][5].Id, W.bags[0][5].Extra = 14790, extra(3)
    wearable(14790, 0x10)
    before = { [BODY] = at(WARD3, 8) }
    start('/usegear reraise') tick(3)
    check(W.worn[HEAD] == 5 and W.worn[BODY] == nil, 'a hat takes a worn cloak off')
    tick(30)
    check(W.done == 1 and same(before), 'the cloak is back and the head bare')

    before = fresh()
    start('/usegear cudgel') tick(30)
    check(W.done == 1 and same(before), 'weapon and shield are back')

    before = fresh()
    W.tp = 700
    check(has(start('/usegear cudgel'), 'TP'), 'outside a fight it says that the TP goes')

    fresh()
    W.status, W.tp = 1, 700
    local out = start('/usegear cudgel')
    check(#sent == 0 and has(out, 'TP') and #lines == 1, 'no weapon swap in a fight: ' .. out)
    out = start('/usegear dart')
    check(#sent == 0 and has(out, 'TP'), 'nor ammo that may take the bow off: ' .. out)
    start('/usegear warp ring')
    check(#sent == 1, 'a ring in a fight is fine')

    before = fresh()
    start('/usegear cudgel') tick(2)
    W.status = 1
    tick(10)
    check(W.uses == nil and same(before) and said('fight'), 'a fight starts while it waits: the weapon comes back')
end

-- a use that fails
do
    local function case(label, set, at_)
        local before = fresh()
        start('/usegear warp ring')
        tick(3)
        set()
        tick(at_ or 60)
        check(same(before) and noFile(), label .. ': the old gear is back: ' .. table.concat(lines, ' | '))
        return before
    end
    case('refused', function() W.refuseUse = true end)
    check(W.uses == 1, 'refused: it does not try again')
    case('no answer', function() W.silent = true end)
    case('moved', function()
        tick(9)
        check(W.castEnd ~= nil, 'moved: it was under way')
        W.castEnd = nil
        answer(0x028, actor(9, INTERRUPT))
    end, 6)
    check(said('not used'), 'moved: it says so')
    case('no end seen', function() tick(9) W.castEnd = nil end)
    case('a cutscene when it is ready', function() W.status = 4 tick(20) check(W.uses == nil, 'nothing is used in a cutscene') W.status = 0 end)
    case('dead', function() W.status = 3 end)
    case('stopped', function()
        local out = start('/usegear stop')
        check(#lines == 1 and has(out, 'Warp Ring'), 'stop says so: ' .. out)
    end, 5)
    check(W.uses == nil, 'stopped: not used')
    check(has(run('/usegear stop'), 'Nothing'), 'nothing to stop')

    fresh()
    W.refuseEquip = true
    start('/usegear warp ring') tick(15)
    check(W.uses == nil and noFile() and said('did not') and count('old gear is back') == 0, 'the server does not put it on: ' .. table.concat(lines, ' | '))
end

-- zone changes
do
    local before = fresh()
    start('/usegear warp ring') tick(12)
    check(W.castEnd ~= nil, 'under way')
    tick(8)
    W.zoning, W.index = true, 0
    zone(2)
    local n = #sent
    tick(10)
    check(#sent == n, 'nothing is sent while zoning')
    W.zoning, W.index, W.status = false, 0x0456, 4
    tick(60)
    check(#sent == n, 'nor in the cutscene after it')
    W.status = 0
    tick(10)
    check(same(before) and noFile(), 'after a warp the old gear comes back')

    before = fresh()
    start('/usegear warp ring') tick(3)
    zone(1)
    tick(15)
    check(W.uses == nil and same(before) and said('zone'), 'zoned before it was ready, into the Mog House: gear back')

    -- the bags are still empty just after a zone change
    before = fresh()
    start('/usegear warp ring') tick(3)
    zone(2)
    local bags = W.bags
    W.bags = {}
    tick(12)
    W.bags = bags
    tick(10)
    check(same(before), 'it waits for the bags')
end

-- unload, crash, another character
do
    local function reload()
        handlers = {}
        dofile(ROOT .. '/addons/usegear/usegear.lua')
        lines = {}
    end
    local before = fresh()
    start('/usegear warp ring') tick(3)
    handlers.unload()
    check(#lines > 0, 'the unload says something')
    -- what it sent still reaches the server
    while seen < #sent do seen = seen + 1 local b = sent[seen].bytes serverEquip(b[5], b[6], b[7]) end
    check(same(before), 'an unload puts the gear back')
    check(not noFile(), 'but keeps the note, for it cannot look')
    reload()
    tick(10)
    check(noFile() and same(before) and #lines == 0, 'the next load looks, and is quiet when all is well')

    before = fresh()
    start('/usegear warp ring') tick(3)
    reload() -- a crash: no unload event
    tick(10)
    check(same(before) and noFile() and said('old gear is back'), 'after a crash the next load puts it back')

    before = fresh()
    start('/usegear warp ring') tick(3)
    reload()
    W.id = 0x01020999
    tick(10)
    check(W.worn[RING1] == at(WARD3, 7) and not noFile(), 'another character is left alone')
    W.id = ME
    tick(10)
    check(same(before) and noFile(), 'until the right one is back')
    handlers.unload()
end

-- something else changes the gear
do
    fresh()
    start('/usegear warp ring') tick(3)
    W.worn[RING1] = 9
    tick(30)
    check(W.uses == nil and W.worn[RING1] == 9 and W.worn[RING2] == 2 and noFile(), 'a gear set took the slot: it stays')
    check(said('something else'), 'and it says so: ' .. table.concat(lines, ' | '))

    fresh()
    start('/usegear warp ring') tick(3)
    W.worn[RING2] = 9
    tick(30)
    check(W.done == 1 and W.worn[RING1] == 1 and W.worn[RING2] == 9, 'a change in another slot is his own')

    fresh()
    start('/usegear warp ring') tick(3)
    W.bags[0][1] = nil
    tick(200)
    check(said('Old Ring') and not noFile(), 'the old ring is gone from its place: it says which: ' .. table.concat(lines, ' | '))
    local n = #sent
    tick(60)
    check(#sent == n, 'and stops trying')
    W.bags[0][1] = { Id = 100, Count = 1, Extra = '', Flags = 0 }
    start('/usegear stop') tick(10)
    check(W.worn[RING1] == 1 and noFile(), 'stop tries once more')
end

-- a piece that works only while it is worn
do
    local before = fresh()
    start('/usegear haste') tick(20)
    check(W.done == 1 and W.worn[WAIST] == at(WARD3, 10) and said('stays on'), 'the belt stays on for its effect: ' .. table.concat(lines, ' | '))
    zone(2) tick(20)
    check(W.worn[WAIST] == at(WARD3, 10), 'also over a zone change')
    tick(200)
    check(same(before) and noFile(), 'and goes when the effect is over')
    before = fresh()
    start('/usegear haste') tick(20)
    start('/usegear stop') tick(5)
    check(same(before), 'or with stop')

    -- the list in the addon against the scripts of the server: every charged piece whose script ends the effect on unequip
    local function names_in(file)
        local f = assert(io.open(ROOT .. '/sql/' .. file, 'r'))
        local out = {}
        for id, name in f:read('*a'):gmatch("%((%d+),'([^']*)'") do out[name] = tonumber(id) end
        f:close()
        return out
    end
    local gear, want, bonus = names_in('item_equipment.sql'), {}, { [23867] = 249, [25725] = 249 }
    local is_gear = {}
    for _, id in pairs(gear) do is_gear[id] = true end -- (by id: the two tables spell some names differently)
    for name, id in pairs(names_in('item_usable.sql')) do
        local f = is_gear[id] and io.open(ROOT .. '/scripts/items/' .. name .. '.lua', 'r')
        if f then
            local text = f:read('*a')
            f:close()
            local buff = text:match('hasStatusEffect%(xi%.effect%.(%u+)%)')
            if buff == 'DEDICATION' or buff == 'COMMITMENT' then bonus[id] = buff == 'DEDICATION' and 249 or 579 end
            if text:find('onItemUnequip', 1, true) then want[id] = tonumber(text:match('duration = (%d+)')) or true end
        end
    end
    local f = assert(io.open(ROOT .. '/addons/usegear/usegear.lua', 'r'))
    local source = f:read('*a')
    local list, n = source:match('local WHILE_WORN = (%b{})'), 0
    f:close()
    for buff, ids in source:match('local BONUS = (%b{})'):gmatch('%[(%d+)%] = (%b{})') do
        for id in ids:gmatch('%d+') do
            check(bonus[tonumber(id)] == tonumber(buff), 'a bonus piece: ' .. id)
            bonus[tonumber(id)] = nil
        end
    end
    check(next(bonus) == nil, 'no bonus piece is missing: ' .. tostring(next(bonus)))
    for id, secs in (list or ''):gmatch('%[(%d+)%] = (%d+)') do
        n = n + 1
        check(want[tonumber(id)] == tonumber(secs), 'works only while worn: ' .. id)
        want[tonumber(id)] = nil
    end
    check(n > 0 and next(want) == nil, 'none is missing: ' .. tostring(next(want)))
end

-- nothing starts when it cannot work
do
    RES[15763] = { Name = { 'Emperor Band' }, Type = 5, MaxCharges = 3, Targets = 1 }
    wearable(15763, 0x6000, 1, 5)
    local function no(label, part, set, cmd)
        fresh()
        set()
        local out = start(cmd or '/usegear warp ring')
        check(#sent == 0 and #lines == 1 and has(out, part) and noFile(), label .. ': ' .. out)
    end
    no('job', 'job', function() RES[28540].Jobs = 4 end)
    RES[28540].Jobs = ALL_JOBS
    no('race', 'race', function() RES[28540].Races = 4 end)
    RES[28540].Races = ALL_RACES
    no('level', 'level 36', function() W.level, W.trueLevel = 20, 20 end, '/usegear cudgel')
    no('level sync', 'level 36', function() W.level = 20 end, '/usegear cudgel')
    no('no charge', 'no charge', function() W.bags[WARD3][8].Extra = extra(0) end, '/usegear cloak')
    no('reuse time', '50 seconds', function() W.bags[WARD3][8].Extra = extra(5, 50) end, '/usegear cloak')
    no('two fit', 'Warp Cudgel', function() end, '/usegear warp')
    no('Mog House', 'Mog House', function() zone(1) end)
    zone(2)
    no('cutscene', 'cutscene', function() W.status = 4 end)
    no('dead', 'knocked out', function() W.status = 3 end)
    no('crafting', 'craft', function() W.status = 44 end)
    no('fishing', 'fish', function() W.status = 40 end)
    no('zoning', 'zones', function() W.index = 0 end)
    no('bazaar', 'bazaar', function() W.bags[WARD3][7].Price = 500 end)
    no('exp bonus', 'bonus', function() W.buffs = { 253, 249, -1 } W.bags[WARD3][12] = { Id = 15763, Count = 1, Extra = extra(2) } end,
        '/usegear emperor band')
    check(not has(run('/usegear'), 'Emperor'), 'nor is it in the list then')
    no('exp bonus, worn', 'bonus', function() W.buffs = { 249 } W.bags[WARD3][12] = { Id = 15763, Count = 1, Extra = extra(2) }
        W.worn[RING2] = at(WARD3, 12) end, '/usegear emperor band')
    check(has(run('/usegear'), 'Emperor Band: not while another bonus'), 'the list says it for a worn one')
    fresh()
    W.buffs, W.bags[WARD3][12] = { 253, 579 }, { Id = 15763, Count = 1, Extra = extra(2) }
    start('/usegear emperor band')
    check(#sent == 1, 'a bonus of the other kind is not in the way')
    start('/usegear stop') tick(10)
    no('for a target only', 'yourself', function() W.bags[WARD3][7].Id = 18000 end, '/usegear soul')

    -- an equip delay from the last time it was worn does not count: it starts anew
    fresh()
    W.bags[WARD3][7].Extra = extra(1, -5, 6)
    start('/usegear warp ring')
    check(#sent == 1, 'an old equip delay is no wait')

    -- one at a time
    tick(3)
    local n = #sent
    local out = start('/usegear cloak')
    check(#sent == 0 and #lines == 1 and has(out, 'Warp Ring') and has(out, 'stop'), 'one at a time: ' .. out .. n)
    check(has(run('/usegear'), 'Magic Cloak'), 'the list still works')
    start('/usegear stop') tick(10)
end

-- worn pieces come first, as before
do
    fresh()
    W.worn[RING1] = at(WARD3, 7)
    start('/usegear warp')
    check(#sent == 1 and sent[1].id == 0x37, 'a worn piece is used as before, although a carried one fits too')
    tick(12)
    check(#sent == 1 and W.worn[RING1] == at(WARD3, 7) and noFile(), 'and stays on')
    start('/usegear warp cudgel')
    check(#sent == 1 and sent[1].id == 0x50, 'the full name of a carried piece takes that one')
    start('/usegear stop') tick(10)

    -- the kind of the piece instead of its real name (Anil typed "emperor ring" for the Emperor Band)
    fresh()
    RES[15763] = { Name = { 'Emperor Band' }, Type = 5, MaxCharges = 3, Targets = 1 }
    wearable(15763, 0x6000, 1, 5)
    W.bags[WARD3][12] = { Id = 15763, Count = 1, Extra = extra(3), Flags = 0 }
    local got = start('/usegear emperor ring')
    check(#sent == 1 and sent[1].bytes[5] == 12, 'carried, by its kind: ' .. got)
    start('/usegear stop') tick(10)
    W.worn[RING2] = at(WARD3, 12)
    start('/usegear Emperor Ring')
    check(#sent == 1 and sent[1].id == 0x37 and sent[1].bytes[15] == 12, 'worn, by its kind')
    tick(12)
    for _, text in ipairs({ 'emperor belt', 'ring', 'emperor earring', 'old ring' }) do
        fresh()
        W.bags[WARD3][12] = { Id = 15763, Count = 1, Extra = extra(3), Flags = 0 }
        got = start('/usegear ' .. text)
        check(#sent == (text == 'ring' and 1 or 0), 'no wrong guess for ' .. text .. ': ' .. got)
        start('/usegear stop') tick(10)
    end

    -- the list shows only what he can wear now
    fresh()
    W.level = 20
    local out = run('/usegear')
    check(has(out, 'Warp Ring: ready') and not has(out, 'Cudgel'), 'the list leaves out what he cannot wear: ' .. out)
end

realPrint(string.format('usegear: %d passed, %d failed', passed, failed))
if failed > 0 then os.exit(1) end
