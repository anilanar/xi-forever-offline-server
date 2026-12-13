-----------------------------------
-- Auto-assist for your own character (written for Anil, 2026-12-12). Goes with !gambits on: when a squad mate or bot in
-- your party is fighting a monster near you, your character draws its weapon on that monster, so the gambit engine has
-- a fight to act in while you are AFK. It never moves you (the server can't walk a player), so stand at camp.
--   !autoassist on [Name]   on; with a name, only assist that party member (e.g. your tank)
--   !autoassist off
--   !autoassist             show the setting
-- Lives in modules/custom/late so server updates keep it. Delete this file (and restart) to remove it.
-----------------------------------
require('modules/module_utils')
-----------------------------------
local m = Module:new('zz_gambits_autoassist')

local ON_VAR     = 'AUTOASSIST_ON'   -- char var: 1 = on
local CHECK_SECS = 2
local RANGE      = 25                -- yalms from you to the monster (the game refuses past 30)
local leaders    = {}                -- [char id] = lower-case name to assist, or nil for anyone

local function say(player, text)
    player:printToPlayer('[AutoAssist] ' .. text, xi.msg.channel.SYSTEM_3)
end

local function pickFoe(player)
    local want = leaders[player:getID()]
    local best, bestDist = nil, nil
    for _, member in pairs(player:getPartyWithTrusts() or {}) do
        if member:getID() ~= player:getID() and member:isAlive() and member:isEngaged() then
            local name = string.lower(member:getName() or '')
            local packet = member.getPacketName and string.lower(member:getPacketName() or '') or name
            if want == nil or want == name or want == packet then
                local foe = member:getTarget()
                if foe ~= nil and foe:isAlive() and foe:getObjType() == xi.objType.MOB then
                    local d = player:checkDistance(foe)
                    if d <= RANGE and (bestDist == nil or d < bestDist) then
                        best, bestDist = foe, d
                    end
                end
            end
        end
    end

    return best
end

local function check(player)
    if player:getCharVar(ON_VAR) ~= 1 or not player:isAlive() or player:isEngaged() then
        return
    end

    if player:hasStatusEffect(xi.effect.HEALING) then
        return -- resting: leave it (squad mates wake you with their own rules)
    end

    local foe = pickFoe(player)
    if foe ~= nil then
        player:engage(foe:getTargID())
    end
end

local function watch(player)
    player:addListener('TICK', 'AUTOASSIST', function(p)
        if os.time() >= p:getLocalVar('AUTOASSIST_AT') then
            p:setLocalVar('AUTOASSIST_AT', os.time() + CHECK_SECS)
            local ok, err = pcall(check, p)
            if not ok then
                print('[autoassist] ' .. tostring(err))
            end
        end
    end)
end

m:addOverride('xi.player.onGameIn', function(player, firstLogin, zoning)
    local result = super(player, firstLogin, zoning)
    if player:getCharVar(ON_VAR) == 1 and not (BotIsBot and BotIsBot(player:getID())) then
        watch(player)
    end

    return result
end)

local command = {}
command.cmdprops = { permission = 0, parameters = 'ss' }
command.onTrigger = function(player, word, name)
    word = string.lower(word or '')
    if word == 'on' then
        player:setCharVar(ON_VAR, 1)
        leaders[player:getID()] = name and string.lower(name) or nil
        watch(player)
        say(player, 'On: you join fights ' .. (name and ('of ' .. name) or 'of anyone in your party') ..
            ' within ' .. RANGE .. ' yalms. Use !gambits on so your character acts in them.')
    elseif word == 'off' then
        player:setCharVar(ON_VAR, 0)
        player:removeListener('AUTOASSIST')
        say(player, 'Off.')
    else
        say(player, string.format('Auto-assist is %s%s. (!autoassist on [Name] | off)',
            player:getCharVar(ON_VAR) == 1 and 'on' or 'off',
            leaders[player:getID()] and (', assisting ' .. leaders[player:getID()]) or ''))
    end
end

xi.module.registerCommand('autoassist', command)

return m
