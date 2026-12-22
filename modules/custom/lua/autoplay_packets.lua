-----------------------------------
-- The two messages with which auto-play (late/zz_autoplay.lua) tells the game client "the server moves you", and where to.
-- Only the client gets to know: for the server the character is not charmed, so its player's controller and gambits stay on.
--
-- Both are what the server sends itself (src/map/packets/char_status.cpp and char_update.cpp), with the charm flag added.
-- tests/test_autoplay_packets.lua compares them with the layout in those files: run it after each server update.
-- Not readable from Lua, so shown as "off" while he is driven: the marks for /away, /anon, bazaar, recruiting and job master.
-----------------------------------
local ffi = require('ffi')

local P = {}

local DEATH_SECS = 66 * 60 -- what the server sends for a living character (GetTimeUntilDeathHomepoint and 6 minutes)
local VANA_EPOCH = 1009810800
local ICONS      = 32

-- (a union: with two pointers of different types, compiled code may read the bytes before the number is written)
local float = ffi.new('union { float value; uint8_t bytes[4]; }')

local function packet(id, size)
    local b = {}
    for i = 1, size do
        b[i] = 0
    end

    b[1], b[2] = id, size / 2 -- (9 bits id, 7 bits size in units of 4 bytes)
    return b
end

-- value as so many bytes at this place (counted from 0, as in the server's files)
local function put(b, at, value, count)
    for i = 1, count do
        b[at + i] = value % 256
        value     = math.floor(value / 256)
    end
end

local function putFloat(b, at, value)
    float.value = value
    for i = 0, 3 do
        b[at + 1 + i] = float.bytes[i]
    end
end

local function flag(on, value)
    return on and value or 0
end

-- the colour of the linkshell he wears, or nil
local function pearl(player)
    local shell = player:getEquippedItem(xi.slot.LINK1)
    local color = shell and shell:getExData().color
    return color and { color.r * 16 + 15, color.g * 16 + 15, color.b * 16 + 15 } or nil
end

-- 0x037: driven true sets the mode, false ends it
function P.status(player, driven)
    local b = packet(0x037, 0x60)
    for i = 1, ICONS do
        b[4 + i] = 0xFF
    end

    local count = 0
    for _, effect in ipairs(player:getStatusEffects()) do
        local icon = effect:getIcon()
        if icon ~= 0 and count < ICONS then
            b[5 + count] = icon % 256
            local at     = 0x4D + math.floor(count / 4)
            b[at]        = b[at] + (flag(icon >= 256 and icon < 512, 1) + flag(icon >= 512, 2)) * 4 ^ (count % 4)
            count        = count + 1
        end
    end

    local shell     = pearl(player)
    local allegiance = player:getAllegiance()
    put(b, 0x24, player:getID(), 4)
    put(b, 0x28, flag(player:isSeekingParty(), 0x10) + player:getGender() * 0x100 + flag(player:canUseMisc(xi.zoneMisc.TREASURE), 0x200) +
        player:getSize() * 0x800 + player:getHPP() * 0x10000 + flag(shell, 0x2000000) + player:getVisibleGMLevel() * 0x20000000, 4)
    put(b, 0x2C, player:getSpeed() + flag(player:getWallhack(), 0x1000) +
        flag(player:hasStatusEffectByFlag(xi.effectFlag.INVISIBLE), 0x8000) + player:getBaseSpeed() * 0x20000 + flag(driven, 0x40000000), 4)
    b[0x31] = player:getAnimation()
    if shell then
        b[0x32], b[0x33], b[0x34] = shell[1], shell[2], shell[3]
    end

    local pet = player:getPet()
    put(b, 0x34, (pet and pet:getTargID() or 0) * 8 + flag(player:hasStatusEffect(xi.effect.TERROR), 0x80000) + allegiance * 0x200000, 4)
    put(b, 0x38, flag(player:hasStatusEffect(xi.effect.SNEAK), 4) + flag(player:getNewPlayer(), 8) + flag(player:getMentor(), 0x10) + allegiance * 0x100, 4)
    put(b, 0x3C, 60 * DEATH_SECS, 4)
    put(b, 0x40, GetSystemTime() - VANA_EPOCH + DEATH_SECS, 4)
    put(b, 0x44, player:getCostume(), 2)

    local colure = player:getStatusEffect(xi.effect.COLURE_ACTIVE)
    b[0x59] = flag(player:hasStatusEffect(xi.effect.WIDENED_COMPASS), 0x10) + 0x10 + (colure and colure:getPower() % 16 + 0x40 or 0)
    b[0x5A] = math.floor(player:getHitboxSize() * 10)
    b[0x5D] = 0x7B
    return b
end

-- 0x00D: his place and facing. at = { x, y, z, rot }; walked = a number that grows while he moves; targid = who he looks at
function P.place(player, at, walked, targid)
    local b          = packet(0x00D, 0x48)
    local shell      = pearl(player)
    local allegiance = player:getAllegiance()
    put(b, 0x04, player:getID(), 4)
    put(b, 0x08, player:getTargID(), 2)
    b[0x0B] = 1 + 4 -- (position and general)
    b[0x0C] = at.rot
    putFloat(b, 0x0C, at.x)
    putFloat(b, 0x10, at.y)
    putFloat(b, 0x14, at.z)
    put(b, 0x18, walked % 0x2000 + flag(player:getWallhack(), 0x8000) + targid * 0x20000, 4)
    b[0x1D], b[0x1E] = player:getSpeed(), player:getBaseSpeed()
    b[0x1F], b[0x20] = player:getHPP(), player:getAnimation()
    put(b, 0x20, flag(player:canUseMisc(xi.zoneMisc.TREASURE), 8) + player:getSize() * 0x200 + flag(player:isSeekingParty(), 0x800) +
        player:getGender() * 0x8000 + flag(shell, 0x20000) + player:getVisibleGMLevel() * 0x1000000 + flag(player:getWallhack(), 0x8000000) +
        flag(player:hasStatusEffectByFlag(xi.effectFlag.INVISIBLE), 0x20000000), 4)
    if shell then
        b[0x25], b[0x26], b[0x27] = shell[1], shell[2], shell[3]
    end

    b[0x28] = 8 -- the charm flag
    put(b, 0x28, flag(player:hasStatusEffect(xi.effect.TERROR), 0x10) + allegiance * 0x100 + flag(player:hasStatusEffect(xi.effect.SNEAK), 0x200000) +
        flag(player:getNewPlayer(), 0x800000) + flag(player:getMentor(), 0x1000000), 4)

    local colure = player:getStatusEffect(xi.effect.COLURE_ACTIVE)
    b[0x43] = flag(player:hasStatusEffect(xi.effect.WIDENED_COMPASS), 0x10) + 0x10 + (colure and colure:getPower() % 16 + 0x40 or 0)
    b[0x44] = math.floor(player:getHitboxSize() * 10)
    return b
end

return P
