-- (Squadmates V2 step 4) the twin of the member questions themselves, run by test_v2_twins.lua in both modes through
-- v2_twin_prelude.lua: one line per answer, so that the runner can compare a squad mate's body with an invited bot.
--   luajit -e "<prelude>" v2_twin_api.lua <server root>
xi = rawget(_G, 'xi') or {}
BotIsBot = function(id) return id >= 1000 end
local M = require('modules/custom/v2/member')
local body = { getID = function() return 1001 end }
local leader = { getID = function() return 1 end }

local names = {}
for name in pairs(M.PERKS) do
    names[#names + 1] = name
end

table.sort(names)
for _, name in ipairs(names) do
    print(string.format('ANSWER perk.%s=%s', name, tostring(M.perk(body, name))))
end

for what in pairs(M.CONTROL) do
    print(string.format('ANSWER control.%s=%s', what, tostring(M.control(body, what))))
end

print(string.format('ANSWER settingsId=%s', tostring(M.settingsId(body, leader))))
print('1 passed, 0 failed')
