-----------------------------------
-- The era bell trade point and Altedour must move together.
-----------------------------------
describe("Pieuje's Decision in Fei'Yin", function()
    it('spawns Altedour next to the Tavnazia Bell trade point', function()
        local player = xi.test.world:spawnPlayer({ zone = xi.zone.FEIYIN, job = xi.job.WHM, level = 60 })
        local qm     = player.entities:get('qm1')
        local mob    = player.entities:get(zones[xi.zone.FEIYIN].mob.ALTEDOUR_I_TAVNAZIA)
        local spawn  = mob:getSpawnPos()
        local dx     = spawn.x - qm:getXPos()
        local dy     = spawn.y - qm:getYPos()
        local dz     = spawn.z - qm:getZPos()

        assert(dx * dx + dy * dy + dz * dz < 4, 'Altedour and the trade point use different FeiYin layouts')
        player:addQuest(xi.questLog.SANDORIA, xi.quest.id.sandoria.PIEUJES_DECISION)
        player:addItem(xi.item.TAVNAZIA_BELL)
        player.actions:tradeNpc('qm1', { xi.item.TAVNAZIA_BELL })
        mob.assert:isSpawned()
        assert(not player:hasItem(xi.item.TAVNAZIA_BELL), 'the accepted bell must be consumed')
        mob:despawn()
    end)
end)
