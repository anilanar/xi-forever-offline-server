-----------------------------------
-- Bot coach (written for Anil, 2026-12-13): the bots in your party rethink their own Rule Sets with Claude.
-- The logic is in modules/custom/lua/bots_coach.lua; this file only plugs it in, so bots.lua is not edited and server
-- updates keep it (modules/custom is not touched by updates).
--   !coach on       on, dry run (bots say what they would change; nothing is applied)
--   !coach live     apply the changes        !coach dry   back to dry run        !coach off   off, bots back to their old rules
--   !coach now      rethink now              !coach model sonnet|opus|haiku
--   !coach why|undo|lock|unlock <Name>       !coach clean   delete all your coach sets
--   !coach role <Name> tank|offtank|healer|backup|nuker|debuffer|melee|ranged|auto   (v2: you pick the bot's role)
-- Needs claude-bridge\coach.py running on the PC (the Claude bridge starts it). Delete this file (and restart) to remove it.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('zz_bots_coach')

local okC, C = pcall(require, 'modules/custom/lua/bots_coach')
local okR, R = pcall(require, 'modules/custom/lua/squad_rulesets')
local okS, St = pcall(require, 'modules/custom/lua/squad_rulesets_store')
local okP, P = pcall(require, 'modules/custom/lua/bots_party')

if not (okC and okR and okS and type(C) == 'table' and type(R) == 'table' and type(St) == 'table') then
    print('[coach] the bot coach is off: ' .. tostring(not okC and C or (not okR and R or (not okS and St or 'a part is missing'))))
    return m
end

C.setup({
    R = R, St = St, P = okP and type(P) == 'table' and P or nil,
    botIsBot = function(id)
        return type(BotIsBot) == 'function' and BotIsBot(id) == true
    end,
    botChat = function(id, text)
        if type(BotChat) == 'function' then
            BotChat(id, 4, text)
        end
    end,
})

local function watch(player)
    player:addListener('TICK', 'BOTS_COACH', function(p)
        if os.time() >= p:getLocalVar('COACH_AT') then
            p:setLocalVar('COACH_AT', os.time() + 1)
            local ok, err = pcall(C.tick, p)
            if not ok then
                print('[coach] ' .. string.gsub(tostring(err), '%%', ' pct'))
            end
        end
    end)
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if not (type(BotIsBot) == 'function' and BotIsBot(player:getID())) and player:getCharVar('COACH_MODE') > 0 then
        watch(player)
    end

    return result
end)

-- party chat: a line asking the bots to play differently goes to the coach (and is not answered as chatter)
m:addOverride('xi.bots.partyOrder', function(player, text)
    local ok, taken = pcall(C.onParty, player, text)
    if ok and taken then
        return
    end

    return super(player, text)
end)

local command = {}
command.cmdprops = { permission = 0, parameters = 'sss' }
command.onTrigger = function(player, word, arg, arg2)
    local ok, err = pcall(C.command, player, word, arg, arg2)
    if not ok then
        print('[coach] ' .. string.gsub(tostring(err), '%%', ' pct'))
        player:printToPlayer('[Coach] something went wrong; see the server log.', xi.msg.channel.SYSTEM_3)
    end

    if player:getCharVar('COACH_MODE') > 0 then
        watch(player) -- (addListener with the same name replaces the old one)
    else
        player:removeListener('BOTS_COACH')
    end
end

xi.module.registerCommand('coach', command)

return m
