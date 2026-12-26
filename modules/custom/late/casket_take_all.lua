-----------------------------------
-- Treasure caskets: Take all (2026-12-23, Rambo Commando and Nyssara Veylith; Hurami: yes).
-- Touching an open (or unlocked) casket asks first: Take all, or Choose (the game's own window, one item at a time).
-- A locked casket still has to be opened by its combination. In the areas whose caskets the server makes itself
-- (custom/lua/extra_caskets.lua) everything already comes out at once.
-- What you can't take (a full bag, a temporary item you already hold) stays in the casket.
-----------------------------------
require('modules/module_utils')
require('scripts/globals/caskets')
-----------------------------------
local m = Module:new('casket_take_all')

local CLOSED, OPEN  = 1, 2                          -- [caskets]SPAWNSTATUS
local TEMPORARY     = 1                             -- [caskets]LOOT_TYPE
local MAX_DISTANCE  = 10                            -- you still have to stand by it when you answer

-- the game gives these by the 33 (scripts/globals/caskets.lua multipleItems)
local BULK = set{
    xi.item.HANDFUL_OF_STONE_ARROWHEADS,
    xi.item.HANDFUL_OF_BONE_ARROWHEADS,
    xi.item.HANDFUL_OF_BRONZE_BOLT_HEADS,
    xi.item.HANDFUL_OF_MYTHRIL_BOLT_HEADS,
    xi.item.HANDFUL_OF_DARKSTEEL_BOLT_HEADS,
    xi.item.HANDFUL_OF_SILVER_ARROWHEADS,
    xi.item.BAG_OF_YAGUDO_FLETCHINGS,
    xi.item.HANDFUL_OF_PLATINUM_ARROWHEADS,
}

local function slots(npc)
    local temporary = npc:getLocalVar('[caskets]LOOT_TYPE') == TEMPORARY
    return temporary, temporary and '[caskets]TEMP' or '[caskets]ITEM', temporary and 3 or 4
end

local function countLeft(npc)
    local _, key, last = slots(npc)
    local left = 0
    for slot = 1, last do
        if npc:getLocalVar(key .. slot) > 0 then
            left = left + 1
        end
    end

    return left
end

-- An unlocked casket that is standing there and belongs to this player's party
local function takeable(player, npc)
    local status = npc:getLocalVar('[caskets]SPAWNSTATUS')
    return (status == CLOSED or status == OPEN) and
        npc:getLocalVar('[caskets]LOCKED') == 0 and
        npc:getLocalVar('[caskets]PARTYID') == player:getLeaderID()
end

local function announce(player, message, itemId)
    for _, member in pairs(player:getAlliance()) do
        if member:getZoneID() == player:getZoneID() then
            member:messageName(message, player, itemId, 0, 0, 0, nil)
        end
    end
end

-- The same fade out as the game's own removeChest (local to scripts/globals/caskets.lua)
local function remove(npc)
    npc:clearTimerQueue()
    npc:setUntargetable(true)
    npc:entityAnimationPacket(xi.animationString.STATUS_DISAPPEAR)
    npc:timer(2000, function(chest)
        chest:setAnimationSub(0, false)
        chest:setStatus(xi.status.DISAPPEAR)
        chest:resetLocalVars()
    end)
end

local function takeAll(player, npc)
    local ID = zones[player:getZoneID()]
    local temporary, key, last = slots(npc)

    if npc:getLocalVar('[caskets]SPAWNSTATUS') == CLOSED then
        npc:setAnimationSub(1)
        npc:setLocalVar('[caskets]SPAWNSTATUS', OPEN)
    end

    local full = false
    for slot = 1, last do
        local itemId = npc:getLocalVar(key .. slot)
        if itemId > 0 then
            if temporary then
                if player:hasItem(itemId, xi.inv.TEMP_ITEMS) then
                    player:messageSpecial(ID.text.ALREADY_POSSESS_TEMP)
                elseif player:addTempItem(itemId) then
                    npc:setLocalVar(key .. slot, 0)
                    announce(player, ID.text.PLAYER_OBTAINS_TEMP_ITEM, itemId)
                end
            elseif player:getFreeSlotsCount() == 0 then
                if not full then
                    player:messageSpecial(ID.text.ITEM_CANNOT_BE_OBTAINED, itemId)
                end

                full = true
            elseif player:addItem(itemId, BULK[itemId] and 33 or 1) then
                npc:setLocalVar(key .. slot, 0)
                announce(player, ID.text.PLAYER_OBTAINS_ITEM, itemId)
            end
        end
    end

    if xi.caskets.payExtras then
        xi.caskets.payExtras(player, npc)
    end

    if countLeft(npc) == 0 then
        remove(npc)
    end
end

m:addOverride('xi.caskets.onTrigger', function(player, npc)
    if not takeable(player, npc) then
        return super(player, npc)
    end

    xi.caskets.prepareTemporaryDrops(npc, player:getZoneID())
    if xi.caskets.checkContents then
        xi.caskets.checkContents(player, npc)
    end

    -- Nothing rolled yet (casket_tweaks.lua not loaded), or a golden casket that holds only gil: the game's own way
    local count = countLeft(npc)
    if count == 0 then
        return super(player, npc)
    end

    local chestId = npc:getID()
    local spawned = npc:getLocalVar('[caskets]SPAWNTIME')

    -- the same casket, still there: another one can stand in its place by the time the player answers
    local function still(playerArg)
        local chest = GetNPCByID(chestId)
        if
            chest and
            chest:getLocalVar('[caskets]SPAWNTIME') == spawned and
            takeable(playerArg, chest) and
            playerArg:checkDistance(chest) <= MAX_DISTANCE
        then
            return chest
        end
    end

    player:customMenu({
        title   = string.format('Treasure casket: %d item%s', count, count == 1 and '' or 's'),
        options =
        {
            {
                'Take all',
                function(playerArg)
                    local chest = still(playerArg)
                    if chest then
                        takeAll(playerArg, chest)
                    end
                end,
            },
            {
                'Choose',
                function(playerArg)
                    playerArg:timer(100, function(p)
                        local chest = still(p)
                        if chest then
                            super(p, chest)
                        end
                    end)
                end,
            },
        },
    })
end)

return m
