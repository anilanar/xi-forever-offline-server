-----------------------------------
-- Bot A/B experiments, exp counter (2026-12-14, for Anil): each kill's exp for a bot of an all-bot party is added to its
-- group's total (modules/custom/lua/bots_ab.lua), which bots_hunt.lua prints every 5 minutes. Only counts: the exp
-- itself is left as it was. Delete this file (and restart) to stop counting exp.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('zz_bots_ab')

local ok, AB = pcall(require, 'modules/custom/lua/bots_ab')
if not ok or type(AB) ~= 'table' then
    print('[bots] experiment exp counter is off: ' .. tostring(AB))
    return m
end

m:addOverride('xi.experiencePoints.calculate', function(member, mob, data)
    local result = super(member, mob, data)
    pcall(AB.gained, member, result)
    return result
end)

return m
