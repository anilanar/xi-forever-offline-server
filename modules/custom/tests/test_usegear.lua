-- The usegear addon (addons/usegear/usegear.lua, coordinator issue 663). The real addon runs with a stand-in Ashita: bags,
-- worn slots, a clock, and a list of the packets it sends. The item-use packet is compared with the server's own struct.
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
local party = { GetMemberServerId = function() return W.id end, GetMemberTargetIndex = function() return W.index end }
AshitaCore = {
    GetMemoryManager   = function() return { GetInventory = function() return inv end, GetParty = function() return party end } end,
    GetResourceManager = function() return { GetItemById = function(_, id) return RES[id] end } end,
    GetPacketManager   = function() return { AddOutgoingPacket = function(_, id, p) sent[#sent + 1] = { id = id, bytes = p } end } end,
}
addon  = { path = ROOT .. '/addons/usegear' }
ashita = { events = { register = function(name, _, fn) handlers[name] = fn end } }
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
    W = { id = 0x01020304, index = 0x0456, bags = {}, worn = worn or {} }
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
    local out = run('/usegear warp')
    check(#sent == 0 and has(out, 'not wearing') and has(out, 'Wardrobe 4') and #lines == 1, 'carried but not worn: ' .. out)
    out = run('/usegear xyz')
    check(#sent == 0 and has(out, 'xyz') and #lines == 1, 'not found: ' .. out)
    out = run('/usegear potion')
    check(#sent == 0 and not has(out, 'not wearing'), 'a potion is no gear')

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
    check(not has(out, 'Sniper') and not has(out, 'Cudgel'), 'no piece without a use, none that is not worn')
    check(not has(out, '%'), 'never a percent sign in the chat')
    world({ [8] = { [3] = { 13280 } } }, { [RING1] = at(8, 3) })
    out = run('/usegear')
    check(#lines == 1, 'nothing usable worn: one line: ' .. out)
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

realPrint(string.format('usegear: %d passed, %d failed', passed, failed))
if failed > 0 then os.exit(1) end
