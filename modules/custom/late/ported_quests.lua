-----------------------------------
-- XI: Forever Offline (2026-12-14): quests a character brought in from another server can stand still in
--
-- A character imported mid-quest has the quest accepted but none of the quest's own variables (another server keeps
-- them under its own names, or not at all), so a step that waits for "Prog" stops there.
--
-- Transformations (BLU AF3, Kiltnodi: "ported character from Phoenix ... Waoud just keeps taking gil"): accepted means
-- Waoud's divination and the Imperial Whitegate are done (Prog 1). With no Prog at all, Alzadaal's first trigger area
-- answers as if it were 1, so the quest goes on from there.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('xifo_ported_quests')

m:addOverride('xi.server.onServerStart', function()
    super()

    local ok, err = pcall(function()
        xi.module.modifyInteractionEntry('scripts/quests/ahturhgan/BLU_AF3_Transformations', function(quest)
            local area = quest.sections[2][xi.zone.ALZADAAL_UNDERSEA_RUINS].onTriggerAreaEnter
            area[24] = function(player, triggerArea)
                if quest:getVar(player, 'Prog') <= 1 then
                    return quest:progressEvent(2)
                end
            end
        end)
    end)
    if not ok then
        print('[ported_quests] Transformations was not changed: ' .. tostring(err))
    end
end)

return m
