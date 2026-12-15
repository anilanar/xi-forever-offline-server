-----------------------------------
-- Crystal Boy thank-you tablets (XI: Forever Offline)
-- (2026-12-12) The user: "we will also send this one out to every player in their delivery box, a one time thank you."
-- (2026-12-14, Hurami: "we'll also send a copy to everyone in game too, for the beta testers") the same for the new
-- games: Flappy Moogle (8111) and Forever Folk (8112, only while FOLK_OPEN: its ROM does not ship, see
-- crystalboy_quests.lua). Each tablet is also a Gobbiebag part Bluffnix mends (Parts II-IV).
--
-- For each tablet:
--   * a character that exists when it arrives: one in the delivery box at the next log in, once
--   * a character made afterwards: nothing here. It earns the tablet from Bluffnix, like every other Recollection.
--   Bot players never get one. A character that already has one anywhere is only marked.
--
-- Markers: 1 = sent to the delivery box, 2 = nothing to send (made afterwards, or had one already).
-- crystalboy_quests.lua reads 1 as "this character has it" (one waiting in the delivery box is invisible to the game's
-- own check), so Bluffnix never asks materials for a second one. Keep the two files in step.
-- Nothing is sent while the item is not on the server (custom/sql/crystalboy_items.sql not loaded): it waits.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('duel_recollection_gift')

local FOLK_OPEN = true -- (keep in step with crystalboy_quests.lua)

local GIFTS =
{
    { item = 8110, marker = '[CB]DuelGift',   text = 'the Duel Recollection, a fighting game for your Crystal Boy!' },
    { item = 8111, marker = '[CB]FlappyGift', text = 'the Moogle Recollection: Flappy Moogle for your Crystal Boy!' },
    { item = 8112, marker = '[CB]FolkGift',   text = 'the Folk Recollection: Forever Folk for your Crystal Boy!', open = FOLK_OPEN },
}

local function isBot(player)
    if player:getCharVar('[Bot]Started') ~= 0 then
        return true
    end

    return BotIsBot ~= nil and BotIsBot(player:getID()) and true or false
end

local function onServer(item)
    return GetItemByID == nil or GetItemByID(item) ~= nil
end

local function active(g)
    return g.open ~= false
end

m:addOverride('xi.player.charCreate', function(player)
    super(player)
    for _, g in ipairs(GIFTS) do
        if active(g) and player:getCharVar(g.marker) == 0 then
            player:setCharVar(g.marker, 2)
        end
    end
end)

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if zoning or isBot(player) then
        return result
    end

    local told = false
    for _, g in ipairs(GIFTS) do
        if active(g) and player:getCharVar(g.marker) == 0 then
            -- (a character whose creation this file did not see, e.g. made while the module was off, still counts as new)
            if firstLogin or player:hasItem(g.item) then
                player:setCharVar(g.marker, 2)
            elseif SendItemToDeliveryBox ~= nil and onServer(g.item) then
                -- marked first, so a send never repeats; only a clear failure (2-4) is tried again at the next login
                player:setCharVar(g.marker, 1)
                local code = tonumber(SendItemToDeliveryBox(player:getName(), g.item, 1, 'Forever Offline'))
                if code ~= nil and code >= 2 then
                    player:setCharVar(g.marker, 0)
                    print(string.format('[duel_recollection_gift] delivery box send of %d for %s failed (code %d)', g.item, player:getName(), code))
                else
                    player:printToPlayer('A thank-you from the XI: Forever Offline team is in your delivery box: ' .. g.text, xi.msg.channel.SYSTEM_3)
                    told = true
                end
            end
        end
    end

    if told and not player:hasItem(8100) then
        player:printToPlayer('No Crystal Boy yet? Bluffnix in Lower Jeuno mends one (the first Gobbiebag quest).', xi.msg.channel.SYSTEM_3)
    end

    return result
end)

return m
