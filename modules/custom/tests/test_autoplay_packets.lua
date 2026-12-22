-- The hand-made messages of auto-play (autoplay_packets.lua) against the layout in the server's own files:
--   luajit test_autoplay_packets.lua <server root>
-- It reads the structs out of src/map/packets/char_status.cpp and char_update.cpp, so a server update that moves a field fails here.
local ffi  = require('ffi')
local root = arg and arg[1] or '.'
local passed, failed = 0, 0
local function check(ok, label)
    if ok then passed = passed + 1 else failed = failed + 1; print('FAIL: ' .. label) end
end

-- the structs of one file, each name with a letter in front, as LuaJIT wants them
local function layout(file, letter)
    local handle = assert(io.open(string.format('%s/src/map/packets/%s', root, file), 'r'))
    local text   = handle:read('*a'):gsub('\r', ''):gsub('//[^\n]*', ''):gsub('charStatusFlags::', '')
    handle:close()
    local out, names = {}, {}
    for name, body in text:gmatch('struct ([%w_]+)%s*(%b{});') do
        names[#names + 1] = name
        out[#out + 1]     = string.format('typedef struct %s %s;', body, name)
    end

    local all = table.concat(out, '\n')
    for _, name in ipairs(names) do
        all = all:gsub('%f[%w_]' .. name .. '%f[^%w_]', letter .. name)
    end

    ffi.cdef(all)
end

layout('char_status.cpp', 's_')
layout('char_update.cpp', 'u_')

xi =
{
    slot       = { LINK1 = 16 },
    zoneMisc   = { TREASURE = 0x100 },
    effectFlag = { INVISIBLE = 0x400 },
    effect     = { TERROR = 28, SNEAK = 71, COLURE_ACTIVE = 612, WIDENED_COMPASS = 508 },
}

GetSystemTime = os.time

local on, icons = {}, {}
local player = {}
function player:getID() return 16777217 end
function player:getTargID() return 1027 end
function player:getStatusEffects()
    local list = {}
    for i, icon in ipairs(icons) do list[i] = { getIcon = function() return icon end } end
    return list
end
function player:getStatusEffect(id) return on[id] and { getPower = function() return 5 end } or nil end
function player:hasStatusEffect(id) return on[id] == true end
function player:hasStatusEffectByFlag(flag) return on.invisible == true and flag == 0x400 end
function player:getEquippedItem(slot) return on.shell and slot == 16 and { getExData = function() return { color = { r = 3, g = 15, b = 0, a = 15 } } end } or nil end
function player:getPet() return on.pet and { getTargID = function() return 0x700 end } or nil end
function player:isSeekingParty() return on.seeking == true end
function player:canUseMisc(misc) return misc == 0x100 and not on.town end
function player:getGender() return 1 end
function player:getSize() return 2 end
function player:getHPP() return 87 end
function player:getVisibleGMLevel() return on.gm and 3 or 0 end
function player:getSpeed() return 55 end
function player:getBaseSpeed() return 50 end
function player:getWallhack() return on.wallhack == true end
function player:getAnimation() return 1 end
function player:getAllegiance() return 1 end
function player:getNewPlayer() return on.new == true end
function player:getMentor() return on.mentor == true end
function player:getCostume() return on.costume and 0x1F2 or 0 end
function player:getHitboxSize() return 0.5 end

local P = dofile(root .. '/modules/custom/lua/autoplay_packets.lua')

-- the message as the server's own struct
local function read(b, kind)
    local size = #b
    local data = ffi.new('uint8_t[256]')
    for i = 1, size do
        assert(b[i] >= 0 and b[i] < 256 and b[i] % 1 == 0, 'not a byte: ' .. i .. ' = ' .. tostring(b[i]))
        data[i - 1] = b[i]
    end
    return ffi.cast(kind .. '*', data), size, data
end

-- 0x037, plain
do
    local p, size = read(P.status(player, true), 's_GP_SERV_SERVERSTATUS')
    check(p.id == 0x037 and p.size * 4 == size and size == ffi.sizeof('s_GP_SERV_SERVERSTATUS'), 'status: id and size')
    check(p.UniqueNo == 16777217 and p.server_status == 1, 'status: who, and weapon out')
    check(p.Flags1.CharmFlag == 1 and p.Flags1.Speed == 55 and p.Flags1.SpeedBase == 50, 'status: charm flag, speeds')
    check(p.Flags0.hpp == 87 and p.Flags0.Gender == 1 and p.Flags0.GraphSize == 2 and p.Flags0.unknown_1_9 == 1, 'status: health, looks, treasure pool')
    check(p.Flags2.BallistaFlg == 1 and p.Flags3.BallistaTeam == 1, 'status: nation')
    check(p.BufStatus[0] == 255 and p.BufStatus[31] == 255 and p.BufStatusBits.Status1 == 0, 'status: no icons')
    check(p.Flags4.GeoIndiSize == 1 and p.Flags4.GeoIndiFlag == 0 and p.model_hitbox_size == 5, 'status: no bubble, hitbox')
    check(p.dead_counter1 == 60 * 3960 and math.abs(p.dead_counter2 - (os.time() - 1009810800 + 3960)) <= 1, 'status: alive')
    check(p.Flags0.LinkShellFlag == 0 and p.r == 0 and p.Flags2.PetIndex == 0 and p.costume_id == 0, 'status: nothing that he does not have')
    check(p.Flags1.InvisFlag == 0 and p.Flags3.SilenceFlag == 0 and p.Flags0.LfgFlag == 0 and p.Flags0.GmLevel == 0 and p.Flags1.GmIconFlag == 0, 'status: no marks')
    check(read(P.status(player, false), 's_GP_SERV_SERVERSTATUS').Flags1.CharmFlag == 0, 'status: the flag goes off')
end

-- everything at once, 40 icons
do
    on = { invisible = true, shell = true, pet = true, seeking = true, town = true, gm = true, wallhack = true, new = true, mentor = true, costume = true,
        [28] = true, [71] = true, [612] = true, [508] = true }
    icons = { 40, 0, 300, 600, 255, 256 }
    for i = 1, 34 do icons[#icons + 1] = 511 + i end
    local p = read(P.status(player, true), 's_GP_SERV_SERVERSTATUS')
    check(p.BufStatus[0] == 40 and p.BufStatusBits.Status1 == 0, 'icon 40')
    check(p.BufStatus[1] == 300 - 256 and p.BufStatusBits.Status2 == 1, 'icon 300, and an effect without an icon is left out')
    check(p.BufStatus[2] == 600 - 512 and p.BufStatusBits.Status3 == 2, 'icon 600')
    check(p.BufStatus[3] == 255 and p.BufStatusBits.Status4 == 0 and p.BufStatus[4] == 0 and p.BufStatusBits.Status5 == 1, 'icons 255 and 256')
    check(p.BufStatus[31] == (511 + 27) % 256 and p.BufStatusBits.Status32 == 2 and p.UniqueNo == 16777217, 'the 32nd icon is the last')
    check(p.Flags0.LinkShellFlag == 1 and p.r == 63 and p.g == 255 and p.b == 15, 'the colour of the linkshell')
    check(p.Flags2.PetIndex == 0x700 and p.Flags2.MotStopFlag == 1 and p.Flags2.BallistaFlg == 1, 'pet, terror, nation')
    check(p.Flags1.InvisFlag == 1 and p.Flags1.Hackmove == 1 and p.Flags1.CharmFlag == 1 and p.Flags1.Speed == 55, 'invisible')
    check(p.Flags3.SilenceFlag == 1 and p.Flags3.NewCharacterFlag == 1 and p.Flags3.MentorFlag == 1 and p.Flags3.LfgMasterFlag == 0, 'sneak, new, mentor')
    check(p.Flags0.LfgFlag == 1 and p.Flags0.GmLevel == 3 and p.Flags0.unknown_1_9 == 0 and p.Flags0.hpp == 87 and p.costume_id == 0x1F2, 'seeking, GM, costume')
    check(p.Flags4.GeoIndiFlag == 1 and p.Flags4.GeoIndiElement == 5 and p.Flags4.GeoIndiSize == 2, 'bubble')
end

-- 0x00D
do
    local at   = { x = -287.25, y = -50.5, z = 0, rot = 200 }
    local p, size = read(P.place(player, at, 0x2035, 1044), 'u_GP_SERV_CHAR_PC')
    check(p.id == 0x00D and p.size * 4 == size and size == math.ceil(ffi.offsetof('u_GP_SERV_CHAR_PC', 'GrapIDTbl') / 4) * 4, 'place: id and size')
    check(p.UniqueNo == 16777217 and p.ActIndex == 1027 and p.dir == 200, 'place: who, facing')
    check(p.x == -287.25 and p.z == -50.5 and p.y == 0, 'place: where (the server swaps y and z)')
    check(p.SendFlg.Position == 1 and p.SendFlg.General == 1 and p.SendFlg.Name == 0 and p.SendFlg.Model == 0 and p.SendFlg.Despawn == 0, 'place: what is in it')
    check(p.Flags0.MovTime == 0x35 and p.Flags0.facetarget == 1044 and p.Flags0.RunMode == 0, 'place: moving, target')
    check(p.Speed == 55 and p.SpeedBase == 50 and p.Hpp == 87 and p.server_status == 1, 'place: speeds, health, weapon out')
    check(p.Flags2.CharmFlag == 1 and p.Flags2.PvPFlag == 0 and p.Flags2.GmIconFlag == 0, 'place: charm flag')
    check(p.Flags2.r == 63 and p.Flags2.g == 255 and p.Flags2.b == 15 and p.Flags1.LinkShellFlag == 1, 'place: linkshell')
    check(p.Flags1.GraphSize == 2 and p.Flags1.Gender == 1 and p.Flags1.unknown_0_3 == 0 and p.Flags1.LfgFlag == 1 and p.Flags1.GmLevel == 3, 'place: looks')
    check(p.Flags1.InvisFlag == 1 and p.Flags1.HackMove == 1 and p.Flags0.GroundFlag == 1, 'place: invisible')
    check(p.Flags3.MotStopFlag == 1 and p.Flags3.BallistaTeam == 1 and p.Flags3.SilenceFlag == 1, 'place: terror, nation, sneak')
    check(p.Flags3.NewCharacterFlag == 1 and p.Flags3.MentorFlag == 1 and p.Flags3.TrustFlag == 0, 'place: new, mentor')
    check(p.Flags5.GeoIndiFlag == 1 and p.Flags5.GeoIndiElement == 5 and p.Flags5.GeoIndiSize == 2 and p.ModelHitboxSize == 5, 'place: bubble, hitbox')
    on = {}
    p = read(P.place(player, at, 0, 0), 'u_GP_SERV_CHAR_PC')
    check(p.Flags2.CharmFlag == 1 and p.Flags2.r == 0 and p.Flags1.unknown_0_3 == 1 and p.Flags1.LinkShellFlag == 0, 'place: plain')
    check(p.Flags3.MotStopFlag == 0 and p.Flags3.SilenceFlag == 0 and p.Flags5.GeoIndiSize == 1 and p.Flags5.GeoIndiFlag == 0, 'place: no marks')
end

print(string.format('test_autoplay_packets: %d passed, %d failed', passed, failed))
os.exit(failed == 0 and 0 or 1)
