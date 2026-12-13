-----------------------------------
-- Duel Recollection thank-you (item 8110, XI: Forever Offline, 2026-12-12)
-- The user: "we will also send this one out to every player in their delivery box, a one time thank you."
-- Forever XI Duel is our own fighting game for the Crystal Boy; its Recollection is also the first tablet Bluffnix
-- mends (crystalboy_quests.lua, Gobbiebag Part II).
--
--   * a character that exists when this arrives: one Duel Recollection in the delivery box at the next log in, once
--   * a character made afterwards: nothing here. It earns the tablet from Bluffnix, like every other Recollection.
--   Bot players never get one. A character that already has one anywhere is only marked.
--
-- Marker [CB]DuelGift: 1 = sent to the delivery box, 2 = nothing to send (made afterwards, or had one already).
-- crystalboy_quests.lua reads 1 as "this character has the Duel" (one waiting in the delivery box is invisible to the
-- game's own check), so Bluffnix never asks materials for a second one. Keep the two files in step.
-- Nothing is sent while the item is not on the server (custom/sql/crystalboy_items.sql not loaded): it waits.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('duel_recollection_gift')

local ITEM  = 8110
local GIVEN = '[CB]DuelGift'

local function isBot(player)
    if player:getCharVar('[Bot]Started') ~= 0 then
        return true
    end

    return BotIsBot ~= nil and BotIsBot(player:getID()) and true or false
end

local function onServer()
    return GetItemByID == nil or GetItemByID(ITEM) ~= nil
end

m:addOverride('xi.player.charCreate', function(player)
    super(player)
    if player:getCharVar(GIVEN) == 0 then
        player:setCharVar(GIVEN, 2)
    end
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if zoning or player:getCharVar(GIVEN) ~= 0 or isBot(player) then
        return result
    end

    -- (a character whose creation this file did not see, e.g. made while the module was off, still counts as new)
    if firstLogin or player:hasItem(ITEM) then
        player:setCharVar(GIVEN, 2)
        return result
    end

    if SendItemToDeliveryBox == nil or not onServer() then
        return result
    end

    -- marked first, so a send never repeats; only a clear failure (2-4) is tried again at the next login
    player:setCharVar(GIVEN, 1)
    local code = tonumber(SendItemToDeliveryBox(player:getName(), ITEM, 1, 'Forever Offline'))
    if code ~= nil and code >= 2 then
        player:setCharVar(GIVEN, 0)
        print(string.format('[duel_recollection_gift] delivery box send for %s failed (code %d)', player:getName(), code))
    else
        player:printToPlayer('A thank-you from the XI: Forever Offline team is in your delivery box: the Duel Recollection, a fighting game for your Crystal Boy!', xi.msg.channel.SYSTEM_3)
        if not player:hasItem(8100) then
            player:printToPlayer('No Crystal Boy yet? Bluffnix in Lower Jeuno mends one (the first Gobbiebag quest).', xi.msg.channel.SYSTEM_3)
        end
    end

    return result
end)

return m
